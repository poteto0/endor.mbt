///|
/// A 256-bit unsigned quantity of wei (smallest ETH unit), backed by `BigInt`.
/// Carried on the wire as a minimal `0x`-prefixed hex quantity.
#derive(Eq, Debug)
struct Wei {
  value : BigInt
}

///|
/// Build a wei amount from a small non-negative integer.
pub fn Wei::from_int(n : Int32) -> Wei {
  Wei::{ value: BigInt::from_int(n), }
}

///|
/// Build a wei amount from a `BigInt`.
pub fn Wei::from_bigint(n : BigInt) -> Wei {
  Wei::{ value: n, }
}

///|
/// The underlying `BigInt` value.
pub fn Wei::to_bigint(self : Wei) -> BigInt {
  self.value
}

///|
/// Zero wei.
pub fn Wei::zero() -> Wei {
  Wei::{ value: BigInt::from_int(0), }
}

///|
/// Parse a `0x`-prefixed hex quantity into a wei amount.
pub fn Wei::from_hex(s : String) -> Wei raise CodecError {
  let body = strip_0x(s)
  guard body.length() > 0 else { raise InvalidHex("empty wei quantity: \{s}") }
  let value = @string.parse_bigint(body, radix=16) catch {
    _ => raise InvalidHex("not a hex wei quantity: \{s}")
  }
  Wei::{ value, }
}

///|
/// Encode as a minimal `0x`-prefixed hex quantity.
pub fn Wei::to_hex(self : Wei) -> String {
  "0x" + self.value.to_string(radix=16)
}

///|
/// Read a decimal amount written the way a human writes one — `"1.5"`, `"0.05"`
/// — as the integer of `10^-decimals` units it stands for.
///
/// A `String` and never a `Double`: `0.1` is not representable in binary. An
/// amount finer than `decimals` raises rather than being truncated.
///
/// ```
/// let amount = @types.Wei::from_units("1.5", decimals=18)
/// inspect(amount.to_bigint(), content="1500000000000000000")
/// // six decimals is USDC and every stablecoin like it
/// inspect(@types.Wei::from_units("1.5", decimals=6).to_bigint(), content="1500000")
/// ```
pub fn Wei::from_units(
  value : String,
  decimals~ : Int32,
) -> Wei raise CodecError {
  guard decimals >= 0 else {
    raise InvalidDecimal("a scale cannot be negative: decimals=\{decimals}")
  }
  guard @codec.decimal_parts(value) is Some((int_digits, frac_digits)) else {
    raise InvalidDecimal("not a decimal amount: \{value}")
  }
  guard @codec.decimal_scale(int_digits, frac_digits, decimals~) is Some(digits) else {
    raise InvalidDecimal(
      "\{value} names \{frac_digits.length()} decimals, more than the \{decimals} this holds",
    )
  }
  let value = @string.parse_bigint(digits) catch {
    _ => raise InvalidDecimal("not a decimal amount: \{value}")
  }
  Wei::{ value, }
}

///|
/// Write the amount back as a decimal string, `decimals` places from the right.
///
/// Trailing zeros are folded: at 18 decimals `1500000000000000000` is `"1.5"`.
/// What comes back is the number and nothing else — separators and symbols are
/// the application's. A `decimals` of zero or less is no scale at all.
///
/// ```
/// let balance = @types.Wei::from_int(1500000)
/// inspect(balance.to_units(decimals=6), content="1.5")
/// ```
pub fn Wei::to_units(self : Wei, decimals~ : Int32) -> String {
  @codec.decimal_unscale(self.value.to_string()[:], decimals~)
}

///|
/// `from_units` at 18 decimals — ether, the unit a chain's own balances and
/// values are quoted in.
///
/// ```
/// inspect(@types.Wei::from_ether("0.05").to_bigint(), content="50000000000000000")
/// ```
pub fn Wei::from_ether(value : String) -> Wei raise CodecError {
  Wei::from_units(value, decimals=ETHER_DECIMALS)
}

///|
/// `to_units` at 18 decimals.
///
/// ```
/// inspect(@types.Wei::from_ether("0.05").to_ether(), content="0.05")
/// ```
pub fn Wei::to_ether(self : Wei) -> String {
  self.to_units(decimals=ETHER_DECIMALS)
}

///|
/// `from_units` at 9 decimals — gwei, which is how a gas price is quoted
/// everywhere a human reads one.
///
/// ```
/// inspect(@types.Wei::from_gwei("21.5").to_bigint(), content="21500000000")
/// ```
pub fn Wei::from_gwei(value : String) -> Wei raise CodecError {
  Wei::from_units(value, decimals=GWEI_DECIMALS)
}

///|
/// `to_units` at 9 decimals.
///
/// ```
/// inspect(@types.Wei::from_gwei("21.5").to_gwei(), content="21.5")
/// ```
pub fn Wei::to_gwei(self : Wei) -> String {
  self.to_units(decimals=GWEI_DECIMALS)
}

///|
/// The two scales the chain itself fixes. A token's own `decimals` is whatever
/// the token says — `Erc20::decimals` reads it — and is passed to `from_units`
/// rather than named here.
const ETHER_DECIMALS : Int32 = 18

///|
const GWEI_DECIMALS : Int32 = 9

///|
/// Encode as a JSON hex-quantity string.
pub fn Wei::to_json(self : Wei) -> Json {
  Json::string(self.to_hex())
}

///|
/// Decode from a JSON hex-quantity string.
pub fn Wei::from_json(j : Json) -> Wei raise CodecError {
  match j {
    String(s) => Wei::from_hex(s)
    _ => raise InvalidJson("expected wei string")
  }
}

///|
pub impl Show for Wei with fn output(self, logger) {
  logger.write_string("Wei(\{self.value})")
}

///|
pub extend Wei with Show::{to_string}
