// Learn more about moon.mod configuration:
// https://docs.moonbitlang.com/en/latest/toolchain/moon/module.html
//
// To add a dependency, run this command in your terminal:
//   moon add moonbitlang/x
//
// Or manually declare it in `import`, for example:
// import {
//   "moonbitlang/x@0.4.6",
// }

name = "poteto0/endor"

version = "0.9.0"

readme = "README.mbt.md"

repository = "https://github.com/poteto0/endor.mbt"

license = "MIT"

keywords = [
  "ethereum",
  "web3",
  "dapp",
  "json-rpc",
  "abi",
  "eip-712",
  "wallet",
  "eip-1193",
]

preferred_target = "js"

description = "An Ethereum SDK for MoonBit: typed JSON-RPC reads, contracts through their ABI, and signing — over a browser wallet, a node over HTTP, or a private key held in your own process."

import {
  "moonbitlang/async@0.22.11",
  "moonbitlang/x@0.5.10",
}
