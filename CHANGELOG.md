# Changelog

## [0.1.51](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.50...v0.1.51) (2026-12-30)


### Features

* **preflight:** expose strict JSON validation as a library ([#278](https://github.com/m7kni/brewmdm-agent-core/issues/278)) ([701edb3](https://github.com/m7kni/brewmdm-agent-core/commit/701edb39000012f85c2234fe9f37f28e6f993186))
* **protocol:** adopt BrewMDM Protocol v5.0.0 ([#281](https://github.com/m7kni/brewmdm-agent-core/issues/281)) ([48c88ee](https://github.com/m7kni/brewmdm-agent-core/commit/48c88ee39320df3355e2a5e81fd8990ba52d0c6a))

## [0.1.50](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.49...v0.1.50) (2026-12-28)


### Features

* repin protocol to b70daac for managed catalogue v4 ([#265](https://github.com/m7kni/brewmdm-agent-core/issues/265)) ([3b1312e](https://github.com/m7kni/brewmdm-agent-core/commit/3b1312e1d49eface79fa6e4b63368edd83da3774))

## [0.1.49](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.48...v0.1.49) (2026-12-28)


### Features

* repin protocol to 4d56f23 and add UbuntuSecurityUpdateClient ([#263](https://github.com/m7kni/brewmdm-agent-core/issues/263)) ([83a01e4](https://github.com/m7kni/brewmdm-agent-core/commit/83a01e485dd7073ac768dc8db6ceced6c0080177))

## [0.1.48](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.47...v0.1.48) (2026-12-28)


### Features

* include Ubuntu security assessments in Linux reports ([#261](https://github.com/m7kni/brewmdm-agent-core/issues/261)) ([be0040e](https://github.com/m7kni/brewmdm-agent-core/commit/be0040e30ef8947cddcfbcbb4b36c819ee1bd266))

## [0.1.47](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.46...v0.1.47) (2026-12-27)


### Features

* read version locks for a selected platform ([#258](https://github.com/m7kni/brewmdm-agent-core/issues/258)) ([ff145a4](https://github.com/m7kni/brewmdm-agent-core/commit/ff145a45df07cfd9eb3287c926d7135a31075020))

## [0.1.46](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.45...v0.1.46) (2026-12-27)


### Bug Fixes

* **protocol:** adopt the 4.2.1 inventory validators ([#254](https://github.com/m7kni/brewmdm-agent-core/issues/254)) ([e9efa0c](https://github.com/m7kni/brewmdm-agent-core/commit/e9efa0c5b6f601135b2fdc6fd5fc0ce765f1e3b3))

## [0.1.45](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.44...v0.1.45) (2026-12-27)


### Bug Fixes

* **policy:** support read-only inventory policy selection ([#250](https://github.com/m7kni/brewmdm-agent-core/issues/250)) ([b90c00c](https://github.com/m7kni/brewmdm-agent-core/commit/b90c00cccd4698f3a709996ed3782582f57cbaa5))

## [0.1.44](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.43...v0.1.44) (2026-12-24)


### Bug Fixes

* keep operation evidence writable across clock corrections ([#227](https://github.com/m7kni/brewmdm-agent-core/issues/227)) ([17750e5](https://github.com/m7kni/brewmdm-agent-core/commit/17750e58de9bd6d4ec09b55742b44c40238ff972))
* let a fresh inventory follow a backward clock adjustment ([#230](https://github.com/m7kni/brewmdm-agent-core/issues/230)) ([da99504](https://github.com/m7kni/brewmdm-agent-core/commit/da995042bceb197729cf7d2f59b9426a7dacf1f6))


### Performance Improvements

* **inventory:** index installed names for outdated package reports ([#229](https://github.com/m7kni/brewmdm-agent-core/issues/229)) ([aa1fed0](https://github.com/m7kni/brewmdm-agent-core/commit/aa1fed018a875314091795c2c75ccfecebe8aba0))

## [0.1.43](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.42...v0.1.43) (2026-12-24)


### Bug Fixes

* **reporting:** order operation receipts by server time ([#223](https://github.com/m7kni/brewmdm-agent-core/issues/223)) ([5a3bfb5](https://github.com/m7kni/brewmdm-agent-core/commit/5a3bfb55255ba682668af28a3e8260be0c827bc6))

## [0.1.42](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.41...v0.1.42) (2026-12-24)


### Features

* **reporting:** bind formula sessions and verified policy terms to operations ([#221](https://github.com/m7kni/brewmdm-agent-core/issues/221)) ([15dd440](https://github.com/m7kni/brewmdm-agent-core/commit/15dd4406e0777b059b151a08805192c3b0a4802e))

## [0.1.41](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.40...v0.1.41) (2026-12-24)


### Features

* **operations:** validate and replay formula operation evidence ([#219](https://github.com/m7kni/brewmdm-agent-core/issues/219)) ([3238c87](https://github.com/m7kni/brewmdm-agent-core/commit/3238c87dee9bea108158ca529e3d8c2365a366be))

## [0.1.40](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.39...v0.1.40) (2026-12-24)


### Features

* **policy:** share package operation decisions and recovery rules ([#218](https://github.com/m7kni/brewmdm-agent-core/issues/218)) ([db0edf4](https://github.com/m7kni/brewmdm-agent-core/commit/db0edf4ce2a4a0cc7a4f5ea46a66a41143f68b54))


### Bug Fixes

* preserve repeatable requests on timeout and validate inventory receipts ([#217](https://github.com/m7kni/brewmdm-agent-core/issues/217)) ([5f03649](https://github.com/m7kni/brewmdm-agent-core/commit/5f0364977064a2120526b0c4bdb25ab8e3f5ab5e))
* **reporting:** retry inventory timeouts and validate receipt flags ([#213](https://github.com/m7kni/brewmdm-agent-core/issues/213)) ([f814cb5](https://github.com/m7kni/brewmdm-agent-core/commit/f814cb57603ff9e68fd58aaeac3bcddbee6e95bb))

## [0.1.39](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.38...v0.1.39) (2026-12-24)


### Features

* **policy:** verify signed package policy for offline previews ([#212](https://github.com/m7kni/brewmdm-agent-core/issues/212)) ([9ad2d20](https://github.com/m7kni/brewmdm-agent-core/commit/9ad2d20fa0b72dae361d77d1bce5b4b5f5f6e630))

## [0.1.38](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.37...v0.1.38) (2026-12-24)


### Features

* **protocol:** pin protocol 4.1.0 ([#210](https://github.com/m7kni/brewmdm-agent-core/issues/210)) ([f8add07](https://github.com/m7kni/brewmdm-agent-core/commit/f8add07ffc24b7bfb8f142737e00224a2a5951bb))

## [0.1.37](https://github.com/m7kni/brewmdm-agent-core/compare/v0.1.36...v0.1.37) (2026-12-23)


### Bug Fixes

* **inventory:** report the bottle that Homebrew would pour ([#208](https://github.com/m7kni/brewmdm-agent-core/issues/208)) ([9e79d88](https://github.com/m7kni/brewmdm-agent-core/commit/9e79d88f0cef740f78ba447cf83736633c7ead2e))
