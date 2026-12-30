///|
/// The native currency of a chain, as `wallet_addEthereumChain` describes it
/// (EIP-3085): the token used to pay for gas there.
///
/// ```mbt check
/// test "doc: native currency" {
///   let pol = @types.NativeCurrency::new(name="POL", symbol="POL")
///   inspect(
///     pol.to_json().stringify(),
///     content=(
///       #|{"name":"POL","symbol":"POL","decimals":18}
///     ),
///   )
/// }
/// ```
#derive(Eq, Debug)
struct NativeCurrency {
  name : String
  symbol : String
  decimals : Int32
}

///|
/// Describe a chain's native currency. `decimals` is 18 for every EVM chain in
/// practice, so it defaults to that.
pub fn NativeCurrency::new(
  name~ : String,
  symbol~ : String,
  decimals~ : Int32 = 18,
) -> NativeCurrency {
  NativeCurrency::{ name, symbol, decimals, }
}

///|
/// Encode as the JSON object `wallet_addEthereumChain` expects.
pub fn NativeCurrency::to_json(self : NativeCurrency) -> Json {
  {
    "name": Json(self.name),
    "symbol": Json(self.symbol),
    "decimals": Json(self.decimals),
  }
}

///|
/// Everything a wallet needs in order to add a chain it does not know yet
/// (EIP-3085 / `wallet_addEthereumChain`), which is also what
/// `@provider.switch_or_add_chain` falls back to on a 4902.
///
/// ```mbt check
/// test "doc: chain params" {
///   let params = @types.ChainParams::new(
///     @types.ChainId::polygon(),
///     chain_name="Polygon Mainnet",
///     rpc_urls=["https://polygon-rpc.com"],
///     native_currency=@types.NativeCurrency::new(name="POL", symbol="POL"),
///   )
///   inspect(params.chain_id(), content="ChainId(137)")
/// }
/// ```
#derive(Eq, Debug)
struct ChainParams {
  chain_id : ChainId
  chain_name : String
  rpc_urls : Array[String]
  native_currency : NativeCurrency
  block_explorer_urls : Array[String]
}

///|
/// Describe a chain. `block_explorer_urls` is optional — an empty list leaves
/// the key out of the request, which is how EIP-3085 spells "no explorer".
pub fn ChainParams::new(
  chain_id : ChainId,
  chain_name~ : String,
  rpc_urls~ : Array[String],
  native_currency~ : NativeCurrency,
  block_explorer_urls~ : Array[String] = [],
) -> ChainParams {
  ChainParams::{
    chain_id,
    chain_name,
    rpc_urls,
    native_currency,
    block_explorer_urls,
  }
}

///|
/// The chain these params describe, i.e. the one a wallet ends up on after
/// adding them.
pub fn ChainParams::chain_id(self : ChainParams) -> ChainId {
  self.chain_id
}

///|
/// Encode as the JSON object `wallet_addEthereumChain` expects.
pub fn ChainParams::to_json(self : ChainParams) -> Json {
  let fields = {
    "chainId": self.chain_id.to_json(),
    "chainName": Json(self.chain_name),
    "rpcUrls": Json(self.rpc_urls),
    "nativeCurrency": self.native_currency.to_json(),
  }
  if !self.block_explorer_urls.is_empty() {
    fields["blockExplorerUrls"] = Json(self.block_explorer_urls)
  }
  Json::object(fields)
}
