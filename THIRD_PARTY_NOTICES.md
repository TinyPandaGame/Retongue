# Third-party notices

## LinguaFlow

Copyright (c) 2026 LinguaFlow contributors. The macOS input method incorporates
code from version 0.2.2 under the MIT License. The original notice and full
permission text are in `LICENSE` (bundled as `Retongue-LICENSE.txt`).

## ds-input

Copyright (c) 2026 Max Lv. The standalone translation core adapts the MIT
licensed engine and C interface from revision `8467a16b`. The full license
is in `Core/LICENSE`. No pretrained model or training data is included.

## Rust dependencies

The application includes the core license as `ThirdPartyLicenses/ds-input-LICENSE.txt`.
The original Unicode copyright and permission notices accompany every copy
as `ThirdPartyLicenses/Unicode-ICU4X.txt` and `ThirdPartyLicenses/Unicode-ident.txt`
in the app resources. Other Rust license texts and component versions are listed
in `ThirdPartyLicenses/Rust-LICENSES.txt`.

Tokio is MIT licensed. Reqwest, serde, serde_json and native-tls are available
under MIT or Apache-2.0. For exact versions see `Core/Cargo.lock`.

The URL processing dependencies use ICU4X components under Unicode-3.0.
See `Core/licenses/Unicode-ICU4X.txt` for icu_collections, icu_locale_core,
icu_normalizer, icu_normalizer_data, icu_properties, icu_properties_data,
icu_provider, litemap, potential_utf, tinystr, writeable, yoke, yoke-derive,
zerofrom, zerofrom-derive, zerotrie, zerovec and zerovec-derive.
The unicode-ident build dependency also includes Unicode data under the
notice in `Core/licenses/Unicode-ident.txt`.

## librime

- Project: <https://github.com/rime/librime>
- License: BSD 3-Clause
- Universal macOS runtime 1.17.0, revision 33e7814, BSD 3-Clause.
- The official [release archives](https://github.com/rime/librime/releases/tag/1.17.0)
  supply the runtime, headers and matching OpenCC data. The app embeds
  librime.1.dylib signed for this bundle. No optional Rime plugins are shipped.

## Embedded runtime dependencies

Source revisions follow the [1.17.0 dependency tree](https://github.com/rime/librime/tree/1.17.0/deps).
The component licenses are in the app's ThirdPartyLicenses folder.

| Component | Revision or version | License |
| --- | --- | --- |
| glog | 7b134a5c | BSD 3-Clause |
| LevelDB | 99b3c03b | BSD 3-Clause |
| marisa-trie | 3e87d53b | BSD 2-Clause option |
| OpenCC library and selected conversion data | 1.1.9 (556ed224) | Apache 2.0 |
| yaml-cpp | 2f86d137 | MIT |
| Boost, UTF8-CPP | librime headers and build dependencies | Boost Software License 1.0 |
| darts-clone | 0.32 | BSD 3-Clause |
| RapidJSON headers | 1.1.0 | MIT, including applicable third-party notices |

The complete upstream license texts used for packaging are kept in
`installer/ThirdPartyLicenses/` and copied into each distributable application
bundle under `Contents/Resources/ThirdPartyLicenses/`.

## Rime Prelude

- Project: <https://github.com/rime/rime-prelude>
- License: GNU LGPL 3.0
- Included as the `Vendor/rime-prelude` Git submodule.

## Luna Pinyin

- Project: <https://github.com/rime/rime-luna-pinyin>
- License: GNU LGPL 3.0
- Included as the `Vendor/rime-luna-pinyin` Git submodule.

## Rime Essay

- Project: <https://github.com/rime/rime-essay>
- License: GNU LGPL 3.0
- Included as the `Vendor/rime-essay` Git submodule.

The build copies unmodified Rime YAML and dictionary data into the Chinese input-method bundle. See the `LICENSE` and `AUTHORS` files in each submodule for the full terms and attribution.

## rime-cantonese

Cantonese data by CanCLID (粵語計算語言學基礎建設組) and contributors,
<https://github.com/rime/rime-cantonese/tree/259f0e48>, licensed under
[Creative Commons Attribution 4.0 International](https://creativecommons.org/licenses/by/4.0/).
The Retongue Jyutping schema and dictionary are adapted from jyut6ping3.
The adaptations remove reverse lookup, emoji, tone keys and the maps table,
and disable user dictionaries. The four selected source dictionaries, essay,
symbols and Hong Kong conversion data are distributed separately, unmodified.
The ODbL maps dictionary is excluded. Full terms are provided in
ThirdPartyLicenses/rime-cantonese-CC-BY-4.0.txt.

## Windows TSF shell

The COM factory in Windows/Service.cpp adapts windows/dllmain.cpp from
[madeye/ds-input](https://github.com/madeye/ds-input/tree/8467a16b401f0ce679fe081602208f8247debca7/windows).
Copyright (c) 2026 Max Lv. [MIT license](Windows/LICENSE.ds-input.txt).
The Windows installer includes the license. No upstream IME identifiers or engine are used.

## Windows input engine and data

The Windows package builds librime 1.17.0 from its BSD-3-Clause source
archive with the corresponding MSVC dependencies and Boost 1.89.0 headers.
No Lua, Octagram or Predict plugins are packaged. See Windows/prepare.ps1
for archive hashes. The installer keeps the dictionary sources separate
and generates local indexes during installation. The Windows installation
contains the above notices under licenses, including Rust-LICENSES.txt,
the Unicode notices, core.txt, Rime author and license files, and
cantonese.txt. LICENSE.ds-input.txt accompanies the TSF libraries.
