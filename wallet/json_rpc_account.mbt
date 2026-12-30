///|
/// An account whose key is behind a JSON-RPC endpoint: the browser wallet the
/// page is talking to, or a node with the account unlocked.
///
/// It holds no key — every signature is a request over the same transport, which
/// is why the `Account` methods are asynchronous. The address is given rather
/// than derived, so pass one the endpoint controls.
struct JsonRpcAccount[P] {
  provider : P
  address : @types.Address
}

///|
/// Name the account behind `provider` that signatures are to be asked of.
///
/// ```
/// async fn[P : @provider.Provider] whoever_is_connected(
///   p : P,
/// ) -> @wallet.JsonRpcAccount[P] raise @provider.ProviderError {
///   @wallet.JsonRpcAccount::new(p, @provider.require_account(p))
/// }
/// ```
pub fn[P] JsonRpcAccount::new(
  provider : P,
  address : @types.Address,
) -> JsonRpcAccount[P] {
  { provider, address, }
}

///|
/// Never: a wallet signs and broadcasts in one step, and `eth_signTransaction`
/// — the call that would hand the signed bytes back instead — is not something
/// MetaMask and most other wallets implement.
///
/// `WalletClient::send_transaction` is the way to send one with this kind of
/// account; it asks the wallet to do both at once.
pub impl[P : @provider.Provider] @account.Account for JsonRpcAccount[P] with fn sign_transaction(
  _self : JsonRpcAccount[P],
  _tx : @types.UnsignedTransaction,
) -> @types.Hex raise @account.AccountError {
  raise @account.AccountError::NotSupported(
    "a wallet signs and sends in one step; use WalletClient::send_transaction",
  )
}

///|
/// `personal_sign` over the wire, with the wallet applying the EIP-191 prefix
/// itself.
pub impl[P : @provider.Provider] @account.Account for JsonRpcAccount[P] with fn sign_message(
  self : JsonRpcAccount[P],
  message : @types.Hex,
) -> @types.Hex raise @account.AccountError {
  @provider.sign_message_bytes(self.provider, self.address, message) catch {
    e => raise @account.AccountError::SigningFailed(e.to_string())
  }
}

///|
/// `eth_signTypedData_v4` over the wire.
pub impl[P : @provider.Provider] @account.Account for JsonRpcAccount[P] with fn sign_typed_data(
  self : JsonRpcAccount[P],
  typed_data : @eip712.TypedData,
) -> @types.Hex raise @account.AccountError {
  @provider.sign_typed_data(self.provider, self.address, typed_data) catch {
    e => raise @account.AccountError::SigningFailed(e.to_string())
  }
}

///|
/// Never: a wallet has no authorization-signing call. There is no standard RPC
/// for it and no EIP-1193 method either, so no transport can carry the request.
///
/// A delegation this kind of account is the authority for has to be signed
/// somewhere the key is — a `LocalAccount`, or the wallet's own UI — and handed
/// to `prepare` as an already-signed authorization.
pub impl[P : @provider.Provider] @account.Account for JsonRpcAccount[P] with fn sign_authorization(
  _self : JsonRpcAccount[P],
  _authorization : @types.Authorization,
) -> @types.SignedAuthorization raise @account.AccountError {
  raise @account.AccountError::NotSupported(
    "a wallet has no call that signs an authorization",
  )
}

///|
pub impl[P : @provider.Provider] @account.Account for JsonRpcAccount[P] with fn address(
  self : JsonRpcAccount[P],
) -> @types.Address {
  self.address
}

///|
pub impl[P : @provider.Provider] @account.Account for JsonRpcAccount[P] with fn account_type(
  _self : JsonRpcAccount[P],
) -> String {
  @account.JSON_RPC
}

///|
pub extend JsonRpcAccount with @account.Account::{
  sign_transaction,
  sign_message,
  sign_typed_data,
  sign_authorization,
  address,
  account_type,
}
