///|
/// Everything that can go wrong between a call and its answer, whether the
/// thing at the other end is a browser wallet or a node's HTTP endpoint.
///
/// The variants are cut by **what the caller should do next**, not by where the
/// failure was noticed. `is_retryable` summarizes that reading, and `message` is
/// the line to show a person.
///
/// ```mbt check
/// test "doc: error code test example" {
///   let e = @provider.ProviderError::from_code(4001, "user rejected")
///   inspect(e, content="UserRejected")
/// }
/// ```
#derive(Eq, Debug)
pub(all) suberror ProviderError {
  /// 4001 — the user rejected the request.
  UserRejected
  /// 4100 — the requested account/method is not authorized by the user.
  Unauthorized
  /// 4200 — the provider does not support the requested method.
  UnsupportedMethod
  /// 4900 — the provider is disconnected from all chains.
  Disconnected
  /// 4901 — the provider is disconnected from the requested chain.
  ChainDisconnected
  /// 4902 — the chain is not recognized (e.g. `wallet_switchEthereumChain`).
  UnrecognizedChain
  /// Any other JSON-RPC error (EIP-1474), e.g. `-32603` internal error. This
  /// is the node or the wallet *answering*: it read the request and said no.
  Rpc(code~ : Int32, message~ : String)
  /// The contract refused the call: the node answered with an error carrying
  /// the ABI-encoded revert (EIP-1474 code 3, `execution reverted`).
  ///
  /// `data` is that revert, exactly as it came off the wire: what it *says*
  /// needs the ABI, which is a layer up. `code` and `message` are the node's own.
  Reverted(code~ : Int32, message~ : String, data~ : @types.Hex)
  /// `globalThis.ethereum` is not present — no wallet extension is installed.
  NotInstalled
  /// The request never became an answer: no connection, DNS, TLS, a socket
  /// that closed. Nothing was decided at the other end, so the same call may
  /// well succeed later — `is_retryable` is true.
  Transport(String)
  /// The endpoint answered, with a status that is not 2xx. `429` and `5xx` are
  /// the node asking for a moment; `401` and `403` are an API key that is wrong
  /// or absent, and no retrying fixes those. The URL is carried — with the key a
  /// hosted URL hides already dropped, since this error is printed — because a
  /// dapp reading from several nodes needs to know which one.
  HttpStatus(code~ : Int32, url~ : String, info~ : HttpStatusInfo)
  /// A 2xx body that is not a JSON-RPC answer: it did not parse, it was not an
  /// object, it carried neither `result` nor `error`, or its `id` was not the
  /// one that was sent. Something between here and the node is not speaking
  /// JSON-RPC — a captive portal, a proxy, the wrong URL — and retrying gets
  /// the same body back.
  MalformedResponse(String)
  /// A well-formed answer whose `result` is not the type the method promises.
  /// The `CodecError` is kept as it was raised rather than flattened into a
  /// message, so which field was wrong stays readable by a program;
  /// `method_name` names the call that answered.
  Decode(method_name~ : String, cause~ : @types.CodecError)
  /// A mistake in how the SDK was set up, caught before any I/O: a URL that is
  /// not HTTP, an argument outside its range. It fails identically every time
  /// until the code changes.
  InvalidConfig(String)
  /// A wait the SDK gave up on: `wait_for_receipt` polled past its timeout, or
  /// an HTTP request went unanswered past its deadline. This is what tells a
  /// timeout apart from the `None` a not-yet-mined transaction reads as.
  Timeout(String)
}

///|
/// The rest of what an answer that is not 2xx said: the parts a response may or
/// may not carry, as against the status and the URL, which are on the variant.
///
/// Today that is `Retry-After` alone. A struct rather than another field because
/// `ProviderError` is `pub(all)` — one more field on `HttpStatus` breaks every
/// `catch` that matches it, one more accessor in here breaks nothing.
///
/// ```mbt check
/// test "doc: http status info" {
///   let info = @provider.HttpStatusInfo::new(retry_after=30)
///   debug_inspect(info.retry_after(), content="Some(30)")
///   // nothing said beyond the status
///   debug_inspect(@provider.HttpStatusInfo::new().retry_after(), content="None")
/// }
/// ```
#derive(Eq, Debug)
struct HttpStatusInfo {
  retry_after : Int32?
}

///|
/// What the response said beyond its status. Every argument is optional: an
/// answer that said nothing else is `HttpStatusInfo::new()`.
pub fn HttpStatusInfo::new(retry_after? : Int32) -> HttpStatusInfo {
  HttpStatusInfo::{ retry_after, }
}

///|
/// The seconds the response asked to be left alone for, when it asked. `None`
/// when the header was absent, unreadable, or in the HTTP-date form.
///
/// The retry both providers run already waits this. It is here for a caller
/// retrying by hand, or one that would rather wait longer than the loop will.
pub fn HttpStatusInfo::retry_after(self : HttpStatusInfo) -> Int32? {
  self.retry_after
}

///|
/// Render through the derived `Debug`, so the variant list stays the single
/// source of truth. `Reverted` is the exception: its `data` is a `Hex`, whose
/// derived form is the struct rather than the `0x…` a reader expects.
pub impl Show for ProviderError with fn output(self, logger) {
  match self {
    Reverted(code~, message~, data~) =>
      logger.write_string(
        "Reverted(code=\{code}, message=\"\{message}\", data=\{data})",
      )
    _ => logger.write_string(@debug.to_string(self))
  }
}

///|
pub extend ProviderError with Show::{to_string}

///|
/// Map an EIP-1193 / EIP-1474 numeric error code (with its message) onto a
/// `ProviderError` variant. Unknown codes fall through to `Rpc`, or to
/// `Reverted` when `data` carries the revert the contract raised.
///
/// A code EIP-1193 gives a meaning to keeps that meaning whatever `data` holds:
/// a user who rejected the prompt is `UserRejected` and nothing else.
///
/// ```mbt check
/// test "doc: error from code" {
///   inspect(
///     @provider.ProviderError::from_code(4902, "unknown chain"),
///     content="UnrecognizedChain",
///   )
///   inspect(
///     @provider.ProviderError::from_code(-32603, "boom"),
///     content=(
///       #|Rpc(code=-32603, message="boom")
///     ),
///   )
/// }
/// ```
pub fn ProviderError::from_code(
  code : Int32,
  message : String,
  data? : Json,
) -> ProviderError {
  match code {
    USER_REJECTED => UserRejected
    UNAUTHORIZED => Unauthorized
    UNSUPPORTED_METHOD => UnsupportedMethod
    DISCONNECTED => Disconnected
    CHAIN_DISCONNECTED => ChainDisconnected
    UNRECOGNIZED_CHAIN => UnrecognizedChain
    _ =>
      match data.bind(revert_data) {
        Some(data) => Reverted(code~, message~, data~)
        None => Rpc(code~, message~)
      }
  }
}

///|
/// The EIP-1193 codes, named once: `from_code` reads them, `code` writes them
/// back.
const USER_REJECTED : Int32 = 4001

///|
const UNAUTHORIZED : Int32 = 4100

///|
const UNSUPPORTED_METHOD : Int32 = 4200

///|
const DISCONNECTED : Int32 = 4900

///|
const CHAIN_DISCONNECTED : Int32 = 4901

///|
const UNRECOGNIZED_CHAIN : Int32 = 4902

///|
/// EIP-1474's internal error, which is what an error object that cannot be read
/// falls back to.
const INTERNAL_ERROR : Int32 = -32603

///|
/// The EIP-1474 code a hosted RPC answers with when the caller is over its
/// quota. It arrives inside a 200 response, which is why `HttpStatus(429)` is
/// not the only rate limit there is.
const RATE_LIMITED : Int32 = -32005

///|
/// The ABI-encoded revert hiding in a JSON-RPC error's `data`, if there is one.
///
/// The standards do not settle which key it is under, so every shape nodes write
/// is read: `error.data`, and the once- or twice-nested forms a wallet wrapping
/// a node's answer produces. Anything else is no revert, and stays `Rpc`.
fn revert_data(data : Json) -> @types.Hex? {
  match data {
    String(_) => Some(@types.Hex::from_json(data) catch { _ => return None })
    Object(fields) =>
      match fields.get("data") {
        Some(nested) => revert_data(nested)
        None => fields.get("originalError").bind(revert_data)
      }
    _ => None
  }
}

///|
/// Decode the `{ code, message }` object both EIP-1193 and JSON-RPC carry,
/// through the same code mapping as `from_code`. A member that is absent or of
/// the wrong kind falls back to the internal-error code and an empty message,
/// while a payload that is not an object comes back as `MalformedResponse`.
///
/// ```mbt check
/// test "doc: error from an error object" {
///   inspect(
///     @provider.ProviderError::from_error_object({
///       "code": 4001,
///       "message": "user rejected",
///     }),
///     content="UserRejected",
///   )
/// }
/// ```
pub fn ProviderError::from_error_object(payload : Json) -> ProviderError {
  guard payload is Object(fields) else {
    return MalformedResponse(
      "JSON-RPC error is not an object: \{body_preview(payload.stringify())}",
    )
  }
  let code = match fields.get("code") {
    Some(Number(c, ..)) => c.to_int()
    _ => INTERNAL_ERROR
  }
  let message = match fields.get("message") {
    Some(String(s)) => s
    _ => ""
  }
  ProviderError::from_code(code, message)
}

///|
/// Decode the `ProviderRpcError` object EIP-1193 carries — `{ code, message }` —
/// through the same code mapping as `from_code`. `None` when the payload is
/// not that shape: an event has nowhere to raise to, so it drops one it cannot
/// read rather than inventing a code for it.
fn ProviderError::from_json(payload : Json) -> ProviderError? {
  guard payload is Object(fields) else { return None }
  guard fields.get("code") is Some(Number(_)) else { return None }
  Some(ProviderError::from_error_object(payload))
}

///|
/// One line to put in front of a person: no variant name, no URL, no JSON-RPC
/// code. `Show` is the developer's view of the same error, and the two are
/// deliberately different — `Rpc(code=-32603, …)` belongs in a log, not a dialog.
///
/// The node's own `message` is passed through for `Rpc`, since that is where
/// "insufficient funds for gas * price + value" comes from.
///
/// ```mbt check
/// test "doc: error message" {
///   inspect(@provider.UserRejected.message(), content="You declined the request.")
/// }
/// ```
pub fn ProviderError::message(self : ProviderError) -> String {
  match self {
    UserRejected => "You declined the request."
    Unauthorized => "This site is not authorized to use that account."
    UnsupportedMethod => "Your wallet does not support that request."
    Disconnected => "Your wallet is disconnected."
    ChainDisconnected => "Your wallet is disconnected from that network."
    UnrecognizedChain => "Your wallet does not know that network."
    NotInstalled => "No wallet was found. Install one to continue."
    Rpc(message~, ..) =>
      if message.is_empty() {
        "The network refused the request."
      } else {
        message
      }
    Reverted(..) => "The contract refused the transaction."
    Transport(_) => "Could not reach the network. Check your connection."
    HttpStatus(code~, ..) =>
      match http_status_kind(code) {
        Busy => "The network is busy. Try again in a moment."
        Unauthenticated => "This app is not authorized to use that node."
        NodeTrouble => "The node is having trouble. Try again in a moment."
        Refused => "The node refused the request."
      }
    MalformedResponse(_) | Decode(..) =>
      "The network answered with something this app could not read."
    InvalidConfig(_) => "This app is misconfigured."
    Timeout(_) => "The network did not answer in time."
  }
}

///|
/// Whether waiting and making the same call again is worth anything.
///
/// True for the failures that are about *this attempt* — nothing got through,
/// nothing answered in time, the node asked for a moment. False for everything
/// already decided: a user who said no, a body that will not parse, a URL that
/// is not a URL. A revert is the most firmly decided of all.
///
/// ```mbt check
/// test "doc: is_retryable" {
///   inspect(
///     @provider.Transport("connection refused").is_retryable(),
///     content="true",
///   )
///   inspect(@provider.UserRejected.is_retryable(), content="false")
/// }
/// ```
pub fn ProviderError::is_retryable(self : ProviderError) -> Bool {
  match self {
    Transport(_) | Timeout(_) => true
    HttpStatus(code~, ..) => http_status_kind(code) is (Busy | NodeTrouble)
    Rpc(code~, ..) => code == RATE_LIMITED
    UserRejected
    | Unauthorized
    | UnsupportedMethod
    | Disconnected
    | ChainDisconnected
    | UnrecognizedChain
    | Reverted(..)
    | NotInstalled
    | MalformedResponse(_)
    | Decode(..)
    | InvalidConfig(_) => false
  }
}

///|
/// What an HTTP status means for the caller, which is the only thing either
/// `message` or `is_retryable` wants to know about one. Stated once so the two
/// cannot disagree about whether a `503` is worth another try.
priv enum HttpStatusKind {
  /// 429 — over the quota, for now.
  Busy
  /// 401 / 403 — the API key is wrong or absent. Retrying is pointless.
  Unauthenticated
  /// 5xx — the node or its gateway is unwell.
  NodeTrouble
  /// Anything else a node answers with: a 404 at the wrong path, a 400.
  Refused
}

///|
fn http_status_kind(code : Int32) -> HttpStatusKind {
  if code == 429 {
    Busy
  } else if code == 401 || code == 403 {
    Unauthenticated
  } else if code >= 500 {
    NodeTrouble
  } else {
    Refused
  }
}

///|
/// The EIP-1193 / EIP-1474 code this error was, or would have been, reported
/// under. `None` for the failures that never reached the protocol: nothing
/// connected, nothing parsed, nothing was configured right.
///
/// ```mbt check
/// test "doc: code" {
///   debug_inspect(@provider.UserRejected.code(), content="Some(4001)")
///   debug_inspect(@provider.Transport("boom").code(), content="None")
/// }
/// ```
pub fn ProviderError::code(self : ProviderError) -> Int32? {
  match self {
    UserRejected => Some(USER_REJECTED)
    Unauthorized => Some(UNAUTHORIZED)
    UnsupportedMethod => Some(UNSUPPORTED_METHOD)
    Disconnected => Some(DISCONNECTED)
    ChainDisconnected => Some(CHAIN_DISCONNECTED)
    UnrecognizedChain => Some(UNRECOGNIZED_CHAIN)
    Rpc(code~, ..) | Reverted(code~, ..) => Some(code)
    NotInstalled
    | Transport(_)
    | HttpStatus(..)
    | MalformedResponse(_)
    | Decode(..)
    | InvalidConfig(_)
    | Timeout(_) => None
  }
}

///|
/// JSON-RPC's "method not found". A node that never implemented a method
/// answers with this code.
const METHOD_NOT_FOUND : Int32 = -32601

///|
/// Whether this is a node saying it does not have the method that was called:
/// JSON-RPC's `-32601`, and EIP-1193's `UnsupportedMethod` (4200).
///
/// For the wrappers around a method that is an *extension* rather than a
/// standard, where "the node does not have it" is an answer rather than a
/// failure — `max_priority_fee_per_gas` turns exactly this into `None`.
///
/// ```mbt check
/// test "doc: a method the node does not have" {
///   inspect(
///     @provider.ProviderError::from_code(-32601, "method not found").is_method_not_found(),
///     content="true",
///   )
///   inspect(
///     @provider.InvalidConfig("bad response").is_method_not_found(),
///     content="false",
///   )
/// }
/// ```
pub fn ProviderError::is_method_not_found(self : ProviderError) -> Bool {
  match self {
    UnsupportedMethod => true
    Rpc(code~, ..) => code == METHOD_NOT_FOUND
    _ => false
  }
}

///|
/// How much of a body a message about it may carry.
///
/// Long enough that the first line of an HTML error page, a proxy's notice or
/// a JSON-RPC envelope is all there; short enough that a node answering with a
/// megabyte does not become a megabyte of log.
pub const BODY_PREVIEW_CHARS : Int32 = 256

///|
/// The head of `body`, for a message that says what came back instead of an
/// answer — the bound every `MalformedResponse` this SDK raises is cut to.
///
/// A body is not quoted whole: it has no bound, and what a node echoes back
/// reflects the call that was made. It sits with the error because every
/// transport that raises one owes the same bound.
///
/// ```mbt check
/// test "doc: a body a message may carry" {
///   inspect(
///     @provider.body_preview("<html>502</html>"),
///     content="<html>502</html>",
///   )
///   let long = "x".repeat(1000)
///   inspect(@provider.body_preview(long).length(), content="270")
/// }
/// ```
pub fn body_preview(body : String) -> String {
  // a body can hold no more characters than the code units it is stored in,
  // so this settles the short ones without counting them
  guard body.length() > BODY_PREVIEW_CHARS else { return body }
  let length = body.char_length()
  guard length > BODY_PREVIEW_CHARS else { return body }
  "\{String::from_iter(body.iter().take(BODY_PREVIEW_CHARS))}… (\{length} chars)"
}
