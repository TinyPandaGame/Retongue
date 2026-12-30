# Build from the upstream source archive. No optional plugins or dynamic modules.
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $true
Set-Location "$PSScriptRoot/.."
$root = (Get-Location).Path
$out = "$PSScriptRoot/out"
$stage = "$out/x64"
$work = "$out/runtime"
$env:CARGO_TARGET_DIR = "$out/cargo"
New-Item -Type Directory -Force $work,$stage,"$stage/data/opencc","$stage/licenses" | Out-Null
function Get-Verified($url, $name, $expected) {
    $file = "$work/$name"
    if (!(Test-Path $file)) { curl.exe -fsSL --retry 3 "$url" -o $file }
    if ((Get-FileHash $file).Hash -ne $expected) { throw "Checksum mismatch: $name" }
}
Get-Verified https://codeload.github.com/rime/librime/tar.gz/refs/tags/1.17.0 source.tar.gz a60274da5d8b8a7187e6c7e9ba5023334ed7bdd182535e93c4e96de8cf188377
Get-Verified https://github.com/rime/librime/releases/download/1.17.0/rime-deps-33e7814-Windows-msvc-x64.7z deps.7z 9ef5608d8a54ff52bbad7a9b4128de42b232f8e3dd1f5fd3bff42a0b1bacd7e8
Get-Verified https://archives.boost.io/release/1.89.0/source/boost_1_89_0.tar.bz2 boost.tar.bz2 85a33fa22621b4f314f8e85e1a5e2a9363d22e4f4992925d4bb3bc631b5a0c7a
Push-Location $work
tar.exe -xf source.tar.gz
Copy-Item "librime-1.17.0/src/rime_api*.h" $stage
& "$PSScriptRoot/build.cmd" check
cmake -E tar xf deps.7z
if (!(Test-Path boost_1_89_0/boost/version.hpp)) { cmake -E tar xf boost.tar.bz2 boost_1_89_0/boost }
$src = "$work/librime-1.17.0"
$env:BOOST_ROOT = "$work/boost_1_89_0"
$env:RIME_PLUGINS = ''
cmake -S $src -B build -A x64 "-DCMAKE_PREFIX_PATH=$work" "-DCMAKE_INSTALL_PREFIX=$work/dist" "-DBOOST_ROOT=$env:BOOST_ROOT" "-DCMAKE_CXX_FLAGS=/EHsc /MP /I$env:BOOST_ROOT" -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded -DBUILD_SHARED_LIBS=ON -DBUILD_STATIC=ON -DBUILD_TEST=OFF -DENABLE_LOGGING=OFF -DENABLE_EXTERNAL_PLUGINS=OFF
cmake --build build --config Release --target rime --parallel 4
Copy-Item build/bin/Release/rime.dll $stage
Get-ChildItem build -Filter rime.lib -Recurse | Copy-Item -Destination $stage
Copy-Item "$src/src/rime_api*.h" $stage
Pop-Location
git submodule update --init --depth 1 -- Vendor/rime-luna-pinyin Vendor/rime-essay Vendor/rime-prelude Vendor/rime-cantonese
$dict = "$stage/data"
Copy-Item Vendor/rime-prelude/*.yaml,Vendor/rime-luna-pinyin/*.yaml,Vendor/rime-essay/essay.txt,Resources/Rime/*.yaml $dict
foreach ($x in 'chars','words','lettered','phrase') { Copy-Item "Vendor/rime-cantonese/jyut6ping3.$x.dict.yaml" $dict }
Copy-Item Vendor/rime-cantonese/essay-cantonese.txt,Vendor/rime-cantonese/symbols_cantonese.yaml $dict
Copy-Item Vendor/rime-cantonese/opencc/t2hkf.json,Vendor/rime-cantonese/opencc/HKVariantsFull.txt "$dict/opencc"
foreach ($x in 't2s.json','t2tw.json','t2hk.json','TSPhrases.ocd2','TSCharacters.ocd2','HKVariants.ocd2','TWVariants.ocd2') {
    Copy-Item "$work/share/opencc/$x" "$dict/opencc"
}
if ((Get-ChildItem -Recurse $dict -Filter '*jyut6ping3.maps*') -or (Select-String -Path "$dict/retongue_jyutping*.yaml" -SimpleMatch 'jyut6ping3.maps')) { throw 'Excluded table' }
$licenses = "$stage/licenses"
Copy-Item installer/ThirdPartyLicenses/*,Core/licenses/*,THIRD_PARTY_NOTICES.md,LICENSE $licenses
Copy-Item Core/LICENSE "$licenses/core.txt"
Copy-Item Vendor/rime-cantonese/LICENSE-CC-BY "$licenses/cantonese.txt"
foreach ($sub in 'rime-prelude','rime-essay','rime-luna-pinyin') {
    foreach ($file in 'LICENSE','AUTHORS') {
        if (Test-Path "Vendor/$sub/$file") { Copy-Item "Vendor/$sub/$file" "$licenses/$sub-$file.txt" }
    }
}
cargo build --release --locked --manifest-path Windows/Cargo.toml
Copy-Item "$env:CARGO_TARGET_DIR/release/retongue_typing.dll*" $stage
$env:PYTHONUTF8='1'
cargo metadata --locked --manifest-path Core/Cargo.toml --format-version 1 --filter-platform x86_64-pc-windows-msvc | python scripts/rust-notices.py | Set-Content "$licenses/Rust-LICENSES.txt" -Encoding utf8
