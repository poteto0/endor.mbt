///|
/// A transport and an account, joined: everything needed to write to a chain.
///
/// The two are separate everywhere else because the pairing is the caller's to
/// choose. That is why the client asks the *account* what it is and never the
/// transport: what decides how a transaction goes out is whether the account
/// can hand over signed bytes. Reads need no account and do not come here.
struct WalletClient[P, A] {
  provider : P
  account : A
}

///|
/// Pair a transport with an account.
///
/// ```
/// async fn[P : @provider.Provider] backend_client(
///   p : P,
///   key : @types.Hex,
/// ) -> @types.Address raise Error {
///   let client = @wallet.WalletClient::new(p, @local.LocalAccount::new(key))
///   client.address()
/// }
/// ```
pub fn[P, A] WalletClient::new(provider : P, account : A) -> WalletClient[P, A] {
  { provider, account, }
}

///|
/// Prompt the wallet behind `provider` for an account, and pair it with the same
/// transport — the one call a dapp needs.
///
/// Wallets gate the prompt behind a user gesture, so call it from a click. The
/// address is fixed at the moment of connecting, so a user who switches accounts
/// afterwards is not followed.
///
/// ```
/// async fn connect_and_pay(
///   to : @types.Address,
/// ) -> @types.TxHash raise Error {
///   let wallet = @browser.BrowserProvider::require()
///   let client = @wallet.WalletClient::connect(wallet)
///   client.send(to~, value=@types.Wei::from_ether("0.01"))
/// }
/// ```
pub async fn[P : @provider.Provider] WalletClient::connect(
  provider : P,
) -> WalletClient[P, JsonRpcAccount[P]] raise WalletError {
  let who = @provider.require_account(provider) catch { e => raise Provider(e) }
  WalletClient::new(provider, JsonRpcAccount::new(provider, who))
}

///|
/// The account this client signs as.
pub fn[P, A : @account.Account] WalletClient::address(
  self : WalletClient[P, A],
) -> @types.Address raise WalletError {
  self.account.address() catch {
    e => raise Account(e)
  }
}

///|
/// The value a task carried back, or the failure it kept instead.
fn[T] _or_raise(result : Result[T, WalletError]) -> T raise WalletError {
  match result {
    Ok(value) => value
    Err(e) => raise e
  }
}

///|
/// Fill in everything a transaction needs that the caller did not say.
///
/// The chain id, the nonce, the fees and the gas all come from the node, so this
/// is a round trip even for an account that signs locally. Gas is estimated
/// against current state, which needs a recipient. The fee decides the
/// transaction format: an EIP-1559 pair builds a type-`0x02` envelope, a flat
/// `Legacy` price builds an EIP-155 legacy transaction.
///
/// A non-empty `authorization_list` overrides that and builds a type-`0x04`
/// EIP-7702 transaction, which asks for two things this cannot work out: `to`,
/// because a delegating transaction creates nothing, and `gas`, because
/// `eth_estimateGas` is never told the list and would price the delegations at
/// nothing. The nonce inside each authorization is not this call's — sign it
/// for `nonces`' `authorization`, and pass that answer's `transaction` here.
///
/// ```
/// async fn[P : @provider.Provider, A : @account.Account] pay(
///   client : @wallet.WalletClient[P, A],
///   to : @types.Address,
/// ) -> @types.TxHash raise @wallet.WalletError {
///   let tx = client.prepare(to~, value=@types.Wei::from_ether("0.1"))
///   client.send_transaction(tx)
/// }
/// ```
pub async fn[P : @provider.Provider, A : @account.Account] WalletClient::prepare(
  self : WalletClient[P, A],
  to? : @types.Address,
  value~ : @types.Wei = @types.Wei::zero(),
  data~ : @types.Hex = @types.Hex::from_bytes(b""),
  gas? : @types.Quantity,
  nonce? : @types.Quantity,
  fee? : @types.Fee,
  authorization_list~ : Array[@types.SignedAuthorization] = [],
) -> @types.UnsignedTransaction raise WalletError {
  let from = self.address()
  guard gas is Some(_) || to is Some(_) else {
    raise Incomplete("a contract creation has to say its own gas")
  }
  // What a delegation has to be told, unwrapped here so that the branch which
  // builds one does not ask a second time: a recipient, because it delegates
  // rather than creates, and a gas limit, because `eth_estimateGas` is never
  // shown the authorization list and would price the delegations at nothing.
  let delegation = if authorization_list.is_empty() {
    None
  } else {
    guard to is Some(recipient) else {
      raise Incomplete(
        "a 7702 transaction has a recipient: it delegates, it does not create",
      )
    }
    guard gas is Some(limit) else {
      raise Incomplete(
        "a 7702 transaction has to say its own gas: eth_estimateGas is not told the authorization list",
      )
    }
    Some((recipient, limit))
  }

  let (chain_id, nonce, priced, gas) = @async.with_task_group(group => {
    let chain_id = group.spawn(() => {
      Ok(@provider.chain_id(self.provider)) catch {
        e => Err(Provider(e))
      }
    })
    // if not provided, count tx of pending
    let nonce = group.spawn(() => {
      match nonce {
        Some(nonce) => Ok(nonce)
        None =>
          Ok(@types.Quantity::new(self.pending_count(from))) catch {
            e => Err(e)
          }
      }
    })
    let priced = group.spawn(() => {
      match fee {
        // `Auto`, or nothing at all: the caller left the price open, and on
        // this path there is no wallet to leave it to.
        Some(Auto) | None =>
          Ok(@provider.estimate_fees(self.provider)) catch {
            e => Err(Provider(e))
          }
        Some(named) => Ok(named)
      }
    })
    // estimate gs, if not gas provided
    let gas = group.spawn(() => {
      match (gas, to) {
        (Some(gas), _) => Ok(gas)
        (None, Some(to)) =>
          Ok(
            @provider.estimate_gas(
              self.provider,
              @types.CallRequest::new(to, from~, data~, value~),
            ),
          ) catch {
            e => Err(Provider(e))
          }
        // Ruled out before the group was opened.
        (None, None) =>
          Err(
            Provider(@provider.InvalidConfig("unexpected gas, and to is nil")),
          )
      }
    })
    (chain_id.wait(), nonce.wait(), priced.wait(), gas.wait())
  }) catch {
    // The tasks keep their own failures and a cancellation is no error, so
    // this answers for the type `with_task_group` declares and nothing else.
    e =>
      raise Provider(
        @provider.Transport("preparing the transaction failed: \{e}"),
      )
  }
  let chain_id = _or_raise(chain_id)
  let nonce = _or_raise(nonce)
  let gas = _or_raise(gas)
  let priced = _or_raise(priced)
  if delegation is Some((to, gas)) {
    // A delegating transaction has no legacy form, so the fee has to be the
    // 1559 pair rather than whichever one the chain answered with.
    guard priced is Eip1559(max_fee_per_gas~, max_priority_fee_per_gas~) else {
      raise Incomplete("a 7702 transaction prices its gas the EIP-1559 way")
    }
    return @types.UnsignedTransaction::eip7702(
      chain_id~,
      nonce~,
      max_priority_fee_per_gas~,
      max_fee_per_gas~,
      gas~,
      to~,
      value~,
      data~,
      authorization_list~,
    ) catch {
      // `eip7702` refuses only an empty list, which this branch is not.
      e => raise Incomplete(e.to_string())
    }
  }
  // `estimate_fees` answers with one of the two priced forms and never `Auto`,
  // so that arm is a node that named no fee at all.
  match priced {
    Eip1559(max_fee_per_gas~, max_priority_fee_per_gas~) =>
      @types.UnsignedTransaction::new(
        chain_id~,
        nonce~,
        max_priority_fee_per_gas~,
        max_fee_per_gas~,
        gas~,
        to?,
        value~,
        data~,
      )
    Legacy(gas_price~) =>
      @types.UnsignedTransaction::legacy(
        chain_id~,
        nonce~,
        gas_price~,
        gas~,
        to?,
        value~,
        data~,
      )
    Auto => raise Incomplete("the node named no gas price")
  }
}

///|
/// Send a prepared transaction, whichever way this account can.
///
/// An account that holds its key signs here and the bytes go out as
/// `eth_sendRawTransaction`. An account behind a wallet is handed the whole
/// transaction instead, and signs and broadcasts it in one step.
pub async fn[P : @provider.Provider, A : @account.Account] WalletClient::send_transaction(
  self : WalletClient[P, A],
  tx : @types.UnsignedTransaction,
) -> @types.TxHash raise WalletError {
  if self.account.account_type() == @account.JSON_RPC {
    // A transaction with no request form cannot go through a wallet that signs
    // and broadcasts in one step: the call would drop what it cannot carry.
    guard tx.to_request(from=self.address()) is Some(request) else {
      raise Incomplete("this transaction cannot be sent as eth_sendTransaction")
    }
    return @provider.send_transaction(self.provider, request) catch {
      e => raise Provider(e)
    }
  }
  let signed = self.account.sign_transaction(tx) catch { e => raise Account(e) }
  @provider.send_raw_transaction(self.provider, signed) catch {
    e => raise Provider(e)
  }
}

///|
/// Send in one call, for the common case where the caller has nothing to say
/// about the nonce, the fees or the gas.
///
/// Whatever is left out is filled in by whoever is going to sign: through
/// `prepare` for an account holding its key, and by the wallet otherwise —
/// pinning first would decide numbers the wallet is about to decide again.
///
/// So this is not the way to send a delegation. An EIP-7702 authorization is
/// signed against a particular transaction nonce before the transaction exists,
/// which is the one number that cannot be left to the wallet: `nonces`, then
/// `prepare`, then `send_transaction`.
pub async fn[P : @provider.Provider, A : @account.Account] WalletClient::send(
  self : WalletClient[P, A],
  to? : @types.Address,
  value~ : @types.Wei = @types.Wei::zero(),
  data~ : @types.Hex = @types.Hex::from_bytes(b""),
  gas? : @types.Quantity,
  nonce? : @types.Quantity,
  fee? : @types.Fee,
) -> @types.TxHash raise WalletError {
  if self.account.account_type() == @account.JSON_RPC {
    let request = @types.TransactionRequest::new(
      self.address(),
      to?,
      value~,
      data~,
      gas?,
      nonce?,
      fee?,
    )
    return @provider.send_transaction(self.provider, request) catch {
      e => raise Provider(e)
    }
  }
  self.send_transaction(self.prepare(to?, value~, data~, gas?, nonce?, fee?))
}

///|
/// A `personal_sign` signature over the EIP-191 prefixed message.
pub async fn[P, A : @account.Account] WalletClient::sign_message(
  self : WalletClient[P, A],
  message : String,
) -> @types.Hex raise WalletError {
  self.sign_message_bytes(@types.Hex::from_utf8(message))
}

///|
/// The same over bytes that were never text. See
/// `@provider.sign_message_bytes`.
pub async fn[P, A : @account.Account] WalletClient::sign_message_bytes(
  self : WalletClient[P, A],
  message : @types.Hex,
) -> @types.Hex raise WalletError {
  self.account.sign_message(message) catch {
    e => raise Account(e)
  }
}

///|
/// An `eth_signTypedData_v4` signature over the EIP-712 document.
pub async fn[P, A : @account.Account] WalletClient::sign_typed_data(
  self : WalletClient[P, A],
  typed_data : @eip712.TypedData,
) -> @types.Hex raise WalletError {
  self.account.sign_typed_data(typed_data) catch {
    e => raise Account(e)
  }
}
