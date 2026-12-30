// Examples are a separate MoonBit module: the SDK itself stays dependency-free
// apart from `moonbitlang/async`, while the demo is free to pull in a UI
// library. `moon.work` at the repository root wires `poteto0/endor` here to the
// local checkout instead of the registry.

name = "poteto0/endor-examples-demo"

version = "0.1.0"

license = "MIT"

preferred_target = "js"

description = "Browser demo: connect MetaMask and render the wallet info with Luna"

import {
  "poteto0/endor@0.8.0",
  "mizchi/luna@0.26.7",
  "mizchi/signals@0.6.8",
  "mizchi/js_browser@0.13.1",
}
