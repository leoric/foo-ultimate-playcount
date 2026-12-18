#!/usr/bin/env bash
# Builds the macOS component (universal arm64 + x86_64 by default), runs the core tests and packages
# dist/foo_ultimate_playcount-<version>-macos.fb2k-component.
#
#   scripts/build-macos.sh [--skip-tests] [--arch arm64|x86_64|universal] [--debug] [--clean] [--no-package]
#
# Needs macOS 11+ with Xcode or the Command Line Tools (clang, xcrun, libtool, lipo, codesign, zip).
# Environment:
#   UPC_CODESIGN_IDENTITY  codesign identity for the bundle (default "-", an ad-hoc signature; "" skips signing)
#   UPC_EXTRA_LDFLAGS      extra linker flags
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sdk="$root/sdk"
out="$root/build/macos"
dist="$root/dist"
name=foo_ultimate_playcount
min_macos=11.0          # the SDK's own Xcode projects target 11.0
package_dir=mac         # folder of the bundle inside the .fb2k-component archive

arch=universal; config=release; run_tests=1; package=1; clean=0
while [[ $# -gt 0 ]]; do
    case "$1" in
    --skip-tests) run_tests=0 ;;
    --no-package) package=0 ;;
    --debug) config=debug ;;
    --clean) clean=1 ;;
    --arch) shift; arch="${1:?--arch needs arm64, x86_64 or universal}" ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done

[[ "$(uname -s)" == Darwin ]] || { echo "This script builds the macOS component and must run on macOS." >&2; exit 1; }
for tool in clang clang++ xcrun libtool lipo zip; do
    command -v "$tool" >/dev/null || { echo "Missing tool: $tool (install the Xcode Command Line Tools: xcode-select --install)" >&2; exit 1; }
done
case "$arch" in
universal) archs=(arm64 x86_64) ;;
arm64|x86_64) archs=("$arch") ;;
*) echo "Unknown architecture: $arch" >&2; exit 2 ;;
esac

version="$(sed -n 's/.*UPC_VERSION_STRING "\(.*\)".*/\1/p' "$root/src/version.h")"
[[ -n "$version" ]] || { echo "Could not read the version from src/version.h" >&2; exit 1; }
sysroot="$(xcrun --sdk macosx --show-sdk-path)"
jobs_n="$(sysctl -n hw.ncpu)"
[[ $clean -eq 1 ]] && rm -rf "$out"
mkdir -p "$out"

if [[ $config == debug ]]; then opt=(-O0 -g -DDEBUG=1); else opt=(-O2 -g -DNDEBUG=1); fi

# ---- Sources of the SDK libraries: the same files as its Xcode projects ----
pfc_src=(SmartStrStr.cpp audio_math.cpp audio_sample.cpp base64.cpp bigmem.cpp bit_array.cpp bsearch.cpp
    charDownConvert.cpp cpuid.cpp crashWithMessage.cpp filehandle.cpp filetimetools.cpp guid.cpp nix-objects.cpp
    obj-c.mm other.cpp pathUtils.cpp printf.cpp selftest.cpp sort.cpp splitString2.cpp string-compare.cpp
    string-conv-lite.cpp string-lite.cpp string_base.cpp string_conv.cpp synchro_nix.cpp threads.cpp timers.cpp
    unicode-normalize.cpp utf8.cpp wildcard.cpp)
sdk_src=(abort_callback.cpp advconfig.cpp album_art.cpp app_close_blocker.cpp apple-tools.mm audio_chunk.cpp
    audio_chunk_channel_config.cpp cfg_var.cpp chapterizer.cpp commonObjects-Apple.mm commonObjects.cpp
    completion_notify.cpp configStore.cpp config_io_callback.cpp config_object.cpp console.cpp dsp.cpp
    dsp_manager.cpp file_cached_impl.cpp file_info.cpp file_info_const_impl.cpp file_info_impl.cpp
    file_info_merge.cpp file_operation_callback.cpp filesystem.cpp filesystem_helper.cpp foosort.cpp fsItem.cpp
    guids.cpp hasher_md5.cpp image.cpp input.cpp input_file_type.cpp link_resolver.cpp main_thread_callback.cpp
    mainmenu.cpp mem_block_container.cpp menu_helpers.cpp menu_item.cpp menu_manager.cpp metadb.cpp
    metadb_handle.cpp metadb_handle_list.cpp output.cpp packet_decoder.cpp playable_location.cpp
    playback_control.cpp playlist.cpp playlist_loader.cpp popup_message.cpp preferences_page.cpp replaygain.cpp
    replaygain_info.cpp service.cpp tag_processor.cpp tag_processor_id3v2.cpp threaded_process.cpp
    titleformat.cpp track_property.cpp ui.cpp ui_element.cpp utility.cpp)
helpers_src=(StdAfx.cpp ThreadUtils.cpp VisUtils.cpp VolumeMap.cpp album_art_helpers.cpp cfg_guidlist.cpp
    cfg_var_import.cpp create_directory_helper.cpp cue_creator.cpp cue_parser.cpp cue_parser_embedding.cpp
    cuesheet_index_list.cpp dialog_resize_helper.cpp dropdown_helper.cpp dynamic_bitrate_helper.cpp
    file_list_helper.cpp file_move_helper.cpp file_win32_wrapper.cpp filetimetools.cpp input_helper_cue.cpp
    input_helpers.cpp mp3_utils.cpp packet_decoder_aac_common.cpp packet_decoder_mp3_common.cpp readers.cpp
    seekabilizer.cpp stream_buffer_helper.cpp text_file_loader.cpp text_file_loader_v2.cpp
    track_property_callback_impl.cpp win-systemtime.cpp win32_misc.cpp writer_wav.cpp)
shared_src=(audio_math.cpp shared-apple.mm shared-nix.cpp utf8.cpp)
client_src=(component_client.cpp)
# Ours: C++ with the SDK, Objective-C++ for the Cocoa parts.
own_src=(cleanup.cpp config.cpp import_core.cpp lastfm.cpp lastfm_core.cpp listenbrainz.cpp listenbrainz_core.cpp
    main.cpp maintenance.cpp store.cpp cleanup_mac.mm platform_mac.mm preferences_mac.mm)

common_flags() { # $1 = arch
    printf '%s\n' -arch "$1" -isysroot "$sysroot" -mmacosx-version-min=$min_macos -stdlib=libc++ -fobjc-arc \
        -fvisibility=hidden -fvisibility-inlines-hidden -fno-common "${opt[@]}" \
        -I"$sdk/foobar2000" -I"$sdk" -I"$root/src"
}

# compile_one <arch> <source> <object> [prefix header]
compile_one() {
    local a="$1" src="$2" obj="$3" prefix="${4:-}" flags=() lang=()
    mkdir -p "$(dirname "$obj")"
    while IFS= read -r f; do flags+=("$f"); done < <(common_flags "$a")
    [[ -n "$prefix" ]] && flags+=(-include "$prefix")
    case "$src" in
    *.mm) lang=(-x objective-c++ -std=gnu++20) ;;
    *.cpp) lang=(-x c++ -std=gnu++20) ;;
    esac
    clang++ "${lang[@]}" "${flags[@]}" -c "$src" -o "$obj"
}

# build_lib <arch> <lib name> <source dir> <prefix header or ""> <files...>: builds libname.a, unchanged files are kept.
build_lib() {
    local a="$1" lib="$2" dir="$3" prefix="$4"; shift 4
    local objdir="$out/$a/obj/$lib" objs=() todo=() f obj
    for f in "$@"; do
        obj="$objdir/${f}.o"; objs+=("$obj")
        [[ -f "$obj" && "$obj" -nt "$dir/$f" ]] || todo+=("$f")
    done
    if [[ ${#todo[@]} -gt 0 ]]; then
        echo "  $lib: compiling ${#todo[@]} of $# files ($a)"
        export -f compile_one common_flags
        export out sdk root sysroot min_macos
        export OPT_FLAGS="${opt[*]}"
        printf '%s\n' "${todo[@]}" | xargs -P "$jobs_n" -I{} bash -c \
            'read -r -a opt <<< "$OPT_FLAGS"; compile_one "$0" "$1/$3" "$2/$3.o" "$4"' "$a" "$dir" "$objdir" {} "$prefix"
    fi
    rm -f "$out/$a/lib$lib.a"
    libtool -static -o "$out/$a/lib$lib.a" "${objs[@]}"
}

build_arch() {
    local a="$1" f objs=()
    echo "== $a"
    build_lib "$a" pfc "$sdk/pfc" "$sdk/pfc/pfc-lite.h" "${pfc_src[@]}"
    build_lib "$a" foobar2000_SDK "$sdk/foobar2000/SDK" "$sdk/foobar2000/SDK/foobar2000-sdk-pch.h" "${sdk_src[@]}"
    build_lib "$a" foobar2000_helpers "$sdk/foobar2000/helpers" "$sdk/foobar2000/helpers/StdAfx.h" "${helpers_src[@]}"
    build_lib "$a" shared "$sdk/foobar2000/shared" "$sdk/foobar2000/shared/shared.h" "${shared_src[@]}"
    build_lib "$a" component_client "$sdk/foobar2000/foobar2000_component_client" "" "${client_src[@]}"

    # SQLite is plain C.
    local sqlite_obj="$out/$a/obj/sqlite3.o"
    if [[ ! -f "$sqlite_obj" ]]; then
        echo "  sqlite3.c ($a)"
        mkdir -p "$out/$a/obj"
        clang -arch "$a" -isysroot "$sysroot" -mmacosx-version-min=$min_macos -O2 -w -DSQLITE_OMIT_LOAD_EXTENSION \
            -c "$root/third_party/sqlite/sqlite3.c" -o "$sqlite_obj"
    fi

    # Our own files are rebuilt every time: they are few and their headers are not tracked.
    echo "  $name: compiling ${#own_src[@]} files ($a)"
    local pids=() pid failed=0
    for f in "${own_src[@]}"; do
        compile_one "$a" "$root/src/$f" "$out/$a/obj/own/$f.o" &
        pids+=($!)
        while [[ $(jobs -r | wc -l) -ge $jobs_n ]]; do sleep 0.2; done
    done
    for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
    [[ $failed -eq 0 ]] || { echo "Compiling failed" >&2; exit 1; }
    for f in "${own_src[@]}"; do objs+=("$out/$a/obj/own/$f.o"); done

    # shellcheck disable=SC2086
    clang++ -bundle -arch "$a" -isysroot "$sysroot" -mmacosx-version-min=$min_macos -stdlib=libc++ -fobjc-arc \
        -ObjC -o "$out/$a/$name" "${objs[@]}" "$sqlite_obj" \
        "$out/$a/libcomponent_client.a" "$out/$a/libfoobar2000_SDK.a" "$out/$a/libfoobar2000_helpers.a" \
        "$out/$a/libshared.a" "$out/$a/libpfc.a" \
        -framework Cocoa -framework Foundation -framework AppKit -framework CoreFoundation ${UPC_EXTRA_LDFLAGS:-}
}

for a in "${archs[@]}"; do build_arch "$a"; done

# ---- Core tests (no foobar2000 code), natively ----
if [[ $run_tests -eq 1 ]]; then
    echo "== core tests"
    host="$(uname -m)"
    clang -arch "$host" -isysroot "$sysroot" -O1 -w -DSQLITE_OMIT_LOAD_EXTENSION \
        -c "$root/third_party/sqlite/sqlite3.c" -o "$out/sqlite3-tests.o"
    clang++ -std=gnu++20 -arch "$host" -isysroot "$sysroot" -O1 -Wall -o "$out/core_tests" \
        "$root/tests/core_tests.cpp" "$root/src/store.cpp" "$root/src/import_core.cpp" "$root/src/lastfm_core.cpp" \
        "$root/src/listenbrainz_core.cpp" "$root/src/maintenance.cpp" "$out/sqlite3-tests.o"
    "$out/core_tests"
fi

# ---- Bundle ----
bundle="$out/$name.component"
rm -rf "$bundle"
mkdir -p "$bundle/Contents/MacOS"
inputs=(); for a in "${archs[@]}"; do inputs+=("$out/$a/$name"); done
if [[ ${#inputs[@]} -gt 1 ]]; then
    lipo -create -output "$bundle/Contents/MacOS/$name" "${inputs[@]}"
else
    cp "${inputs[0]}" "$bundle/Contents/MacOS/$name"
fi
cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>$name</string>
    <key>CFBundleIdentifier</key><string>com.github.r1vage.foo-ultimate-playcount</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Ultimate Playcount</string>
    <key>CFBundlePackageType</key><string>BNDL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$version</string>
    <key>LSMinimumSystemVersion</key><string>$min_macos</string>
</dict>
</plist>
PLIST
identity="${UPC_CODESIGN_IDENTITY--}"
if [[ -n "$identity" ]]; then
    codesign --force --sign "$identity" --timestamp=none "$bundle"
fi
echo "Built $bundle"

# ---- Package ----
if [[ $package -eq 1 ]]; then
    mkdir -p "$dist"
    component="$dist/$name-$version-macos.fb2k-component"
    stage="$out/stage"
    rm -rf "$stage" "$component"
    mkdir -p "$stage/$package_dir"
    cp -R "$bundle" "$stage/$package_dir/"
    (cd "$stage" && zip -q -r -y -X "$component" "$package_dir")
    echo "Packaged $component"
fi
