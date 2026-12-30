///|
/// How a transaction offers to pay for its gas.
///
/// The two fee markets are mutually exclusive on the wire — geth rejects a
/// request carrying both — so this is an enum rather than three optional
/// fields. `Auto` sends no fee field and lets the wallet decide, which since
/// London means EIP-1559; `Legacy` means "opt out of it", not "the default".
#derive(Eq, Debug)
pub(all) enum Fee {
  /// Send no fee field; the wallet decides (EIP-1559 on a London chain).
  Auto
  /// EIP-1559 dynamic fee: a total cap and the tip to the block proposer.
  Eip1559(max_fee_per_gas~ : Wei, max_priority_fee_per_gas~ : Wei)
  /// Pre-EIP-1559 flat `gasPrice`, for chains that never forked to London.
  Legacy(gas_price~ : Wei)
}

///|
/// Render through the derived `Debug` representation, so the three cases stay
/// the single source of truth for how a fee prints. `estimate_fees` answers
/// with one of them, and which one is the interesting half of the answer.
pub impl Show for Fee with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
/// Read a fee back off the wire, out of the fields of a transaction a node
/// reported. The mirror of `TransactionRequest::to_json`'s fee arm.
///
/// A dynamic-fee transaction is reported with `gasPrice` *as well*, so the
/// EIP-1559 pair is what decides. A type that prices gas some other way falls
/// through to `Auto`, so that a future type still decodes.
fn Fee::from_fields(fields : Map[String, Json]) -> Fee raise CodecError {
  match
    (
      optional_map(fields, "maxFeePerGas", Wei::from_json),
      optional_map(fields, "maxPriorityFeePerGas", Wei::from_json),
      optional_map(fields, "gasPrice", Wei::from_json),
    ) {
    (Some(max_fee_per_gas), Some(max_priority_fee_per_gas), _) =>
      Eip1559(max_fee_per_gas~, max_priority_fee_per_gas~)
    (_, _, Some(gas_price)) => Legacy(gas_price~)
    _ => Auto
  }
}

///|
/// A transaction to be signed and broadcast: what `eth_sendTransaction` takes.
/// Unlike a `CallRequest` it costs the user money and prompts the wallet, so
/// `from` — the account that will sign — is required and comes first.
///
/// `to` is optional because a transaction without one *deploys* `data`.
/// Everything the wallet can work out for itself is left absent.
///
/// ```
/// let req = @types.TransactionRequest::new(
///   @types.Address::from_string("0x52908400098527886E0F7030069857D2E4169EE7"),
///   to=@types.Address::from_string("0x8617E340B3D01FA5F11F306F4090FD50E238070D"),
///   value=@types.Wei::from_int(1000),
/// )
/// inspect(
///   req.to_json().stringify(),
///   content=(
///     #|{"from":"0x52908400098527886e0f7030069857d2e4169ee7","to":"0x8617e340b3d01fa5f11f306f4090fd50e238070d","value":"0x3e8"}
///   ),
/// )
/// ```
#derive(Eq, Debug)
pub struct TransactionRequest {
  priv from : Address
  priv to : Address?
  priv value : Wei?
  priv data : Hex?
  priv gas : Quantity?
  priv nonce : Quantity?
  priv fee : Fee
  priv access_list : AccessList
  priv authorization_list : Array[SignedAuthorization]
}

///|
/// Describe a transaction sent from `from`. Every other field is optional and
/// left out of the request when absent, which is how the RPC spells
/// "unspecified" — leaving them to the wallet is the normal case. Leaving `to`
/// out is more than that: a transaction with no recipient deploys `data`.
///
/// `access_list` is what the transaction declares it will touch; the empty
/// default is the ordinary transaction. A non-empty `authorization_list` is
/// what makes it an EIP-7702 delegation, and is the one field that names the
/// transaction's type: a request carries no type byte, so the list being there
/// is how a wallet knows to build a `0x04` envelope.
pub fn TransactionRequest::new(
  from : Address,
  to? : Address,
  value? : Wei,
  data? : Hex,
  gas? : Quantity,
  nonce? : Quantity,
  fee~ : Fee = Auto,
  access_list~ : AccessList = [],
  authorization_list~ : Array[SignedAuthorization] = [],
) -> TransactionRequest {
  TransactionRequest::{
    from,
    to,
    value,
    data,
    gas,
    nonce,
    fee,
    access_list: access_list.copy(),
    authorization_list: authorization_list.copy(),
  }
}

///|
/// Encode as the JSON object `eth_sendTransaction` expects. Absent fields are
/// omitted rather than sent as `null`, and the fee fields are exactly the ones
/// the chosen `Fee` names: `maxFeePerGas` and `maxPriorityFeePerGas` for
/// `Eip1559`, `gasPrice` for `Legacy`, and neither for `Auto`. An empty access
/// list is left out too: it declares nothing, and so is an empty authorization
/// list — sending one would ask for a 7702 transaction that delegates nobody.
pub fn TransactionRequest::to_json(self : TransactionRequest) -> Json {
  let fields = { "from": self.from.to_json() }
  if self.to is Some(to) {
    fields["to"] = to.to_json()
  }
  if self.value is Some(value) {
    fields["value"] = value.to_json()
  }
  if self.data is Some(data) {
    fields["data"] = data.to_json()
  }
  if self.gas is Some(gas) {
    fields["gas"] = gas.to_json()
  }
  if self.nonce is Some(nonce) {
    fields["nonce"] = nonce.to_json()
  }
  match self.fee {
    Auto => ()
    Eip1559(max_fee_per_gas~, max_priority_fee_per_gas~) => {
      fields["maxFeePerGas"] = max_fee_per_gas.to_json()
      fields["maxPriorityFeePerGas"] = max_priority_fee_per_gas.to_json()
    }
    Legacy(gas_price~) => fields["gasPrice"] = gas_price.to_json()
  }
  if !self.access_list.is_empty() {
    fields["accessList"] = Json::array(
      self.access_list.map(AccessListItem::to_json),
    )
  }
  if !self.authorization_list.is_empty() {
    fields["authorizationList"] = Json::array(
      self.authorization_list.map(SignedAuthorization::to_json),
    )
  }
  Json::object(fields)
}
