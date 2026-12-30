///|
/// One JSON-RPC call of a batch: the same pair `Provider::request` takes.
///
/// ```
/// let call = @provider.BatchCall::new(
///   method_name="eth_chainId",
///   params=Json::array([]),
/// )
/// inspect(call.method_name(), content="eth_chainId")
/// ```
#derive(Eq, @debug.Debug)
struct BatchCall {
  method_name : String
  params : Json
}

///|
/// Build one call of a batch.
pub fn BatchCall::new(method_name~ : String, params~ : Json) -> BatchCall {
  BatchCall::{ method_name, params, }
}

///|
/// The method this call names.
pub fn BatchCall::method_name(self : BatchCall) -> String {
  self.method_name
}

///|
/// The params this call carries.
pub fn BatchCall::params(self : BatchCall) -> Json {
  self.params
}

///|
/// Answer `calls` with one `request` each, run concurrently, in the order they
/// were given.
///
/// The round trips stay N — EIP-1193 has no batch. What it takes away is the
/// waiting. A call that fails keeps its failure as a value, and `max_concurrent`
/// bounds how many are in flight for an endpoint that rate-limits a fan-out.
///
/// ```
/// async fn balances[P : @provider.Provider](
///   p : P,
///   who : Array[Json],
/// ) -> Array[Result[Json, @provider.ProviderError]] raise @provider.ProviderError {
///   @provider.request_many(
///     p,
///     who.map(w => @provider.BatchCall::new(
///       method_name="eth_getBalance",
///       params=Json::array([w, Json::string("latest")]),
///     )),
///   )
/// }
/// ```
pub async fn[P : Provider] request_many(
  p : P,
  calls : Array[BatchCall],
  max_concurrent? : Int32,
) -> Array[Result[Json, ProviderError]] raise ProviderError {
  let tasks : Array[async () -> Result[Json, ProviderError]] = calls.map(one => {
    () => {
      Ok(p.request(method_name=one.method_name, params=one.params)) catch {
        e => Err(e)
      }
    }
  })
  // An empty batch spawns nothing, so it answers `[]` without a round trip.
  @async.all(tasks[:], max_concurrent?) catch {
    // Each task keeps its own failure and a cancellation is no error, so this
    // answers for the type `@async.all` declares and nothing else.
    e => raise Transport("the batch failed: \{e}")
  }
}
