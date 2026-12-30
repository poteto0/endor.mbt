///|
/// Whether a string is spelled as a Solidity identifier: a letter, `_` or `$`,
/// and then letters, digits and the same.
///
/// A name that is not one carries characters that mean something wherever it is
/// written out — `,`, `(`, `)` in a signature, quotes in generated source — so
/// two such strings can agree while the names differ. Asked before joining.
///
/// ```
/// inspect(@codec.is_solidity_ident("transferFrom"), content="true")
/// inspect(@codec.is_solidity_ident("Mail(address to)"), content="false")
/// ```
pub fn is_solidity_ident(name : String) -> Bool {
  name =~ re"^[A-Za-z_$][A-Za-z0-9_$]*$"
}
