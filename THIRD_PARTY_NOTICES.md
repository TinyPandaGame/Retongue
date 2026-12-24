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
- Version used by the Apple Silicon release build: 1.17.0
- Embedded in distributable application bundles together with its required dynamic-library dependencies.

## Embedded runtime dependencies

The Apple Silicon installer embeds the following libraries required by librime.
Library load paths and code signatures are adjusted for the app bundle.

| Component | Version | License |
| --- | --- | --- |
| gflags | 2.3.1 | BSD 3-Clause |
| glog | 0.7.1 | BSD 3-Clause |
| LevelDB | 1.23 | BSD 3-Clause |
| marisa-trie | 0.3.1 | BSD 2-Clause or LGPL 2.1+ |
| OpenCC (library and selected conversion data) | 1.4.2 | Apache 2.0 |
| Snappy | 1.3.1 | BSD 3-Clause |
| yaml-cpp | 0.9.0 | MIT |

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
