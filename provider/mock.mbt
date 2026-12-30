///|
/// An in-memory `Provider` for tests: a table mapping JSON-RPC method names to
/// canned JSON responses or errors, recording every call. It is also an
/// `EventSource`, so event handling is testable without a wallet.
///
/// ```
/// let mock = @provider.MockProvider::new().on(
///   method_name="eth_chainId",
///   response=Json::string("0x1"),
/// )
/// ignore(mock)
/// ```
///
struct MockProvider {
  responses : Map[String, Json]
  errors : Map[String, ProviderError]
  sequences : Map[String, Array[Answer]]
  calls : Array[(String, Json)]
  /// Registered event listeners, per event name. The `Int` is the id
  /// `unsubscribe` removes by, so cancelling one of several listeners on the
  /// same event removes exactly that one.
  listeners : Map[String, Array[(Int32, (Json) -> Unit)]]
  mut next_listener_id : Int32
}

///|
/// What a mocked method does on one call: answer, or raise.
pub(all) enum Answer {
  /// Answer with this JSON result.
  Answers(Json)
  /// Raise this error instead of answering.
  Raises(ProviderError)
}

///|
/// Create an empty mock provider.
pub fn MockProvider::new() -> MockProvider {
  MockProvider::{
    responses: Map([]),
    errors: Map([]),
    sequences: Map([]),
    calls: [],
    listeners: Map([]),
    next_listener_id: 0,
  }
}

///|
/// Register a canned successful response for `method_name`. Returns the same
/// provider for chaining.
pub fn MockProvider::on(
  self : MockProvider,
  method_name~ : String,
  response~ : Json,
) -> MockProvider {
  self.responses[method_name] = response
  self
}

///|
/// Register a canned error for `method_name`. Returns the same provider for
/// chaining.
pub fn MockProvider::on_error(
  self : MockProvider,
  method_name~ : String,
  error~ : ProviderError,
) -> MockProvider {
  self.errors[method_name] = error
  self
}

///|
/// Register a run of answers for `method_name`: the first call gets the first
/// answer, and so on. Once they run out, calls fall back to whatever `on` /
/// `on_error` registered — which is what a flow that retries needs.
///
/// ```
/// let mock = @provider.MockProvider::new().on_sequence(
///   method_name="wallet_switchEthereumChain",
///   answers=[Raises(UnrecognizedChain), Answers(Json::null())],
/// )
/// ignore(mock)
/// ```
pub fn MockProvider::on_sequence(
  self : MockProvider,
  method_name~ : String,
  answers~ : Array[Answer],
) -> MockProvider {
  self.sequences[method_name] = answers
  self
}

///|
/// The list of `(method_name, params)` calls received so far, in order.
pub fn MockProvider::calls(self : MockProvider) -> Array[(String, Json)] {
  self.calls
}

///|
/// The most recent `(method_name, params)` call, if any.
pub fn MockProvider::last_call(self : MockProvider) -> (String, Json)? {
  self.calls.last()
}

///|
pub impl Provider for MockProvider with fn request(self, method_name~, params~) {
  self.calls.push((method_name, params))
  // a registered run answers first, one entry per call, until it is used up
  if self.sequences.get(method_name) is Some(answers) && !answers.is_empty() {
    return match answers.remove(0) {
      Answers(j) => j
      Raises(e) => raise e
    }
  }
  if self.errors.get(method_name) is Some(e) {
    raise e
  }
  match self.responses.get(method_name) {
    Some(j) => j
    // deliberately *not* `-32601`, which `is_method_not_found` turns into an
    // answer: a test that forgot to register a response must fail loudly
    None => raise InvalidConfig("MockProvider: no response for \{method_name}")
  }
}

///|
pub extend MockProvider with Provider::{request}

///|
/// Register a listener in memory. Each one gets an id, so the returned
/// `Subscription` removes exactly the listener it belongs to and leaves the
/// others on the same event registered.
pub impl EventSource for MockProvider with fn subscribe(self, event~, handler~) {
  let id = self.next_listener_id
  self.next_listener_id = id + 1
  let registered = self.listeners.get_or_init(event, () => [])
  registered.push((id, handler))
  // the array's identity is stable, so cancelling needs nothing else
  Subscription::new(() => registered.retain(entry => entry.0 != id))
}

///|
pub extend MockProvider with EventSource::{subscribe}

///|
/// Fire `event` at every listener subscribed to it, in registration order —
/// what a wallet does when the user switches account or chain.
///
/// The payload is the raw JSON EIP-1193 would carry, so a test can hand a
/// malformed one over and assert the typed helper dropped it.
///
/// ```mbt check
/// test "doc: mock emits an event" {
///   let mock = @provider.MockProvider::new()
///   let seen = []
///   let _ = @provider.on_chain_changed(mock, chain => seen.push(chain))
///   mock.emit(event="chainChanged", payload=Json("0x1"))
///   inspect(seen[0], content="ChainId(1)")
/// }
/// ```
pub fn MockProvider::emit(
  self : MockProvider,
  event~ : String,
  payload~ : Json,
) -> Unit {
  guard self.listeners.get(event) is Some(registered) else { return }
  // iterate a copy: a handler may unsubscribe itself while this walks
  for entry in registered.copy() {
    (entry.1)(payload)
  }
}
