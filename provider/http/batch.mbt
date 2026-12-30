///|
/// One call sitting in the window: what was asked, under which id, and the
/// answer the sender writes back into it.
priv struct Pending {
  id : Int32
  method_name : String
  params : Json
  mut answer : Result[Json, @provider.ProviderError]?
}

///|
/// The window itself. No background task and no lifecycle: a resident flusher
/// would make `HttpProvider` a resource that has to be closed, so the call that
/// finds the window empty becomes the sender and the rest wait on `flushed`.
///
/// `filled` is the other direction: a call that fills the window to `max_size`
/// wakes the sender early.
priv struct Window {
  policy : @provider.BatchPolicy
  pending : Array[Pending]
  flushed : @cond_var.Cond
  filled : @cond_var.Cond
  mut sending : Bool
}

///|
fn Window::new(policy : @provider.BatchPolicy) -> Window {
  Window::{
    policy,
    pending: [],
    flushed: @cond_var.Cond(),
    filled: @cond_var.Cond(),
    sending: false,
  }
}

///|
/// Take a call back out of the window: it gave up before the window closed, so
/// the next batch should not carry a request nobody is waiting for. Ids are
/// unique within a provider, so the id is the identity.
fn Window::drop(self : Window, slot : Pending) -> Unit {
  self.pending.retain(other => other.id != slot.id)
}

///|
/// Put this call in the window and wait for the answer that comes back for its
/// id.
///
/// The loop asks three things: is my answer here, is somebody sending, am I now
/// the sender. A cancellation is not an error and no `catch` sees it, so what
/// has to happen on the way out is a `defer`: the call leaves the window, and a
/// sender hands the role back and wakes the rest, so nothing is stranded.
async fn[T : HttpTransport] HttpProvider::send_batched(
  self : HttpProvider[T],
  window : Window,
  method_name~ : String,
  params~ : Json,
) -> Json raise @provider.ProviderError {
  let id = self.next_id
  self.next_id = id + 1
  let slot = Pending::{ id, method_name, params, answer: None, }
  window.pending.push(slot)
  // once a batch has taken the slot this finds nothing to drop
  errdefer window.drop(slot)
  if window.pending.length() >= window.policy.max_size() {
    window.filled.broadcast()
  }
  for ;; {
    match slot.answer {
      Some(Ok(result)) => return result
      Some(Err(e)) => raise e
      None => ()
    }
    if window.sending {
      window.flushed.wait()
    } else {
      window.sending = true
      // Whatever the send did, the role goes back and the rest are woken: one
      // of them promotes itself on the next pass.
      defer {
        window.sending = false
        window.flushed.broadcast()
      }
      self.flush(window)
    }
  }
}

///|
/// Hold the window open, then send what is in it.
///
/// The drain and the POST are protected from cancellation together, because
/// between them the calls in `batch` are in no window any more: if the sender
/// went away here, nothing would send them and nothing would wake them.
async fn[T : HttpTransport] HttpProvider::flush(
  self : HttpProvider[T],
  window : Window,
) -> Unit raise @provider.ProviderError {
  if window.pending.length() < window.policy.max_size() {
    let _ = @async.with_timeout_opt(window.policy.wait(), () => {
      // asked again in here: this runs in a task of its own, and the window can
      // fill — and `filled` go unheard — before that task gets its turn
      while window.pending.length() < window.policy.max_size() {
        window.filled.wait()
      }
    }) catch {
      e => raise @provider.Transport("the batch window failed: \{e}")
    }
  }
  // Nothing awaits between here and the POST, so the drain cannot be the place
  // a cancellation strands the batch. What does not fit stays for the next
  // window rather than being split into a second POST alongside this one.
  let take = window.policy.max_size().min(window.pending.length())
  let batch = window.pending.drain(0, take)
  if batch.is_empty() {
    return
  }
  // The cancellation this delays until the answers are written lands on
  // whatever the sender awaits next, outside the window.
  @async.protect_from_cancel(() => self.deliver(batch)) catch {
    e => raise @provider.Transport("the batch failed: \{e}")
  }
}

///|
/// POST one batch and write every answer into the call it belongs to.
///
/// It raises nothing: a failure of the whole POST is *each* call's failure, and
/// a caller waiting on `flushed` has to find something in its slot or it waits
/// forever.
async fn[T : HttpTransport] HttpProvider::deliver(
  self : HttpProvider[T],
  batch : Array[Pending],
) -> Unit {
  let answers = self.post_batch(batch) catch {
    e => {
      for slot in batch {
        slot.answer = Some(Err(e))
      }
      return
    }
  }
  for slot in batch {
    slot.answer = Some(
      match answers.get(slot.id) {
        Some(answer) => answer
        None =>
          Err(
            @provider.MalformedResponse(
              "the batch answered nothing for id \{slot.id} (\{slot.method_name})",
            ),
          )
      },
    )
  }
}

///|
/// One POST of a JSON-RPC array, read back as `id` → answer.
///
/// The retry sits here rather than around each call: N calls in one window are
/// one POST, and retrying them separately would turn a single `429` into N
/// resends of a request that was never sent N times.
async fn[T : HttpTransport] HttpProvider::post_batch(
  self : HttpProvider[T],
  batch : Array[Pending],
) -> Map[Int32, Result[Json, @provider.ProviderError]] raise @provider.ProviderError {
  // The bytes are frozen before the first attempt, so a retry resends them
  // rather than building them again.
  let body = Json::array(
    batch.map(slot => {
      envelope(id=slot.id, method_name=slot.method_name, params=slot.params)
    }),
  ).stringify()
  // Every call in a window is idempotent — `request` keeps the send-once ones
  // out — so the batch as a whole is.
  let parsed = @provider.retry_loop_of(policy=self.retry, () => {
    self.send_batch_once(body)
  })
  read_answers(batch, parsed)
}

///|
/// Index a batch response by the id each answer carries.
///
/// An id that was never sent, or one answered twice, says the mapping cannot be
/// trusted at all — and a wrong mapping hands one call another's answer,
/// silently. The whole batch fails instead of guessing.
fn read_answers(
  batch : Array[Pending],
  parsed : Json,
) -> Map[Int32, Result[Json, @provider.ProviderError]] raise @provider.ProviderError {
  guard parsed is Array(elements) else {
    raise @provider.MalformedResponse("batch response is not an array")
  }
  let sent = Set::from_iter(batch.iter().map(slot => slot.id))
  let answers : Map[Int32, Result[Json, @provider.ProviderError]] = Map([])
  for element in elements {
    guard element is Object(fields) else {
      raise @provider.MalformedResponse(
        "a batch answer is not an object: \{@provider.body_preview(element.stringify())}",
      )
    }
    guard fields.get("id") is Some(Number(raw, ..)) else {
      raise @provider.MalformedResponse(
        "a batch answer carries no id: \{@provider.body_preview(element.stringify())}",
      )
    }
    let id = raw.to_int()
    guard sent.contains(id) else {
      raise @provider.MalformedResponse(
        "the batch answered an id it was not sent: \{id}",
      )
    }
    guard !answers.contains(id) else {
      raise @provider.MalformedResponse("the batch answered id \{id} twice")
    }
    answers[id] = read_answer(fields)
  }
  answers
}

///|
/// One attempt at the array: POST, parse, and tell an array of answers from the
/// single error object a node returns when it refused the batch as a whole.
///
/// That object is not one call's failure, so it is raised rather than mapped
/// into an element — which also puts a `{ code: 429 }` inside a 200 back in
/// front of the retry, where it belongs.
async fn[T : HttpTransport] HttpProvider::send_batch_once(
  self : HttpProvider[T],
  body : String,
) -> Json raise @provider.ProviderError {
  let answered = self.transport.post(body)
  let parsed = @json.parse(answered) catch {
    e => raise @provider.MalformedResponse("batch response is not JSON: \{e}")
  }
  match parsed {
    Array(_) => parsed
    Object(fields) =>
      if fields.get("error") is Some(error) && !(error is Null) {
        raise @provider.ProviderError::from_error_object(error)
      } else {
        raise @provider.MalformedResponse(
          "batch response is a single object carrying no error: \{@provider.body_preview(answered)}",
        )
      }
    _ =>
      raise @provider.MalformedResponse(
        "batch response is neither an array nor an error object: \{@provider.body_preview(answered)}",
      )
  }
}
