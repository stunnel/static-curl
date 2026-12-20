#!/bin/sh

# To compile locally, install Docker, clone the Git repository, navigate to the repository directory,
# and then execute the following command:
# ARCHES="x86_64 aarch64" CURL_VERSION=8.20.0 TLS_LIB=openssl \
#     ZLIB_VERSION= CONTAINER_IMAGE=debian:latest \
#     sh curl-static-cross.sh
# script will create a container and compile curl.

# or compile or cross-compile in docker, run:
# docker run --network host --rm -v $(pwd):/mnt -w /mnt \
#     --name "build-curl-$(date +%Y%m%d-%H%M)" \
#     -e RELEASE_DIR=/mnt \
#     -e ARCHES="x86_64 aarch64 armv7 i686 riscv64 s390x" \
#     -e ENABLE_DEBUG=0 \
#     -e CURL_VERSION=8.20.0 \
#     -e TLS_LIB=openssl \
#     -e OPENSSL_VERSION="" \
#     -e OPENSSL_BRANCH="" \
#     -e NGTCP2_VERSION="" \
#     -e NGHTTP3_VERSION="" \
#     -e NGHTTP2_VERSION="" \
#     -e ZLIB_LIB="zlib-ng" \
#     -e ZLIB_VERSION="" \
#     -e ZLIB_NG_VERSION="" \
#     -e LIBUNISTRING_VERSION="" \
#     -e LIBIDN2_VERSION="" \
#     -e LIBPSL_VERSION="" \
#     -e ARES_VERSION="" \
#     -e BROTLI_VERSION="" \
#     -e ZSTD_VERSION="" \
#     -e LIBSSH2_VERSION="" \
#     -e ENABLE_TRURL="" \
#     -e TRURL_VERSION="" \
#     -e LIBC="" \
#     -e ENABLE_MIMALLOC="" \
#     -e MIMALLOC_VERSION="" \
#     -e CURL_PATCHES="" \
#     -e QBT_MUSL_CROSS_MAKE_VERSION="" \
#     -e STATIC_LIBRARY=1 \
#     -e CONTAINER_IMAGE=debian:latest \
#     debian:latest sh curl-static-cross.sh
# Supported architectures: x86_64, aarch64, armv5, armv7, i686, riscv64, s390x,
#                          mips64, mips64el, mips, mipsel, powerpc64le, powerpc


init_env() {
    export DIR=${DIR:-/data};
    export RELEASE_DIR=${RELEASE_DIR:-/mnt};
    export ARCH_HOST=$(uname -m)

    case "${ENABLE_DEBUG}" in
        true|1|yes|on|y|Y)
            ENABLE_DEBUG="--enable-debug" ;;
        *)
            ENABLE_DEBUG="" ;;
    esac

    case "${ZLIB_LIB}" in
        ""|zlib-ng)
            ZLIB_LIB="zlib-ng" ;;
        zlib)
            ;;
        *)
            echo "Unsupported ZLIB_LIB: ${ZLIB_LIB}, must be zlib or zlib-ng";
            exit 1 ;;
    esac
    export ZLIB_LIB

    # Optional curl source patches, see apply_curl_patches and patches/README.md
    export PATCHES_DIR="${PATCHES_DIR:-$(cd "$(dirname "$0")" && pwd)/patches}"

    echo "Source directory: ${DIR}"
    echo "Release directory: ${RELEASE_DIR}"
    echo "Host Architecture: ${ARCH_HOST}"
    echo "Architecture list: ${ARCHES}"
    echo "cURL version: ${CURL_VERSION}"
    echo "TLS Library: ${TLS_LIB}"
    echo "OpenSSL version: ${OPENSSL_VERSION}"
    echo "OpenSSL branch: ${OPENSSL_BRANCH}"
    echo "ngtcp2 version: ${NGTCP2_VERSION}"
    echo "nghttp3 version: ${NGHTTP3_VERSION}"
    echo "nghttp2 version: ${NGHTTP2_VERSION}"
    echo "zlib library: ${ZLIB_LIB}"
    echo "zlib version: ${ZLIB_VERSION}"
    echo "zlib-ng version: ${ZLIB_NG_VERSION}"
    echo "libunistring version: ${LIBUNISTRING_VERSION}"
    echo "libidn2 version: ${LIBIDN2_VERSION}"
    echo "libpsl version: ${LIBPSL_VERSION}"
    echo "brotli version: ${BROTLI_VERSION}"
    echo "zstd version: ${ZSTD_VERSION}"
    echo "libssh2 version: ${LIBSSH2_VERSION}"
    echo "c-ares version: ${ARES_VERSION}"
    echo "trurl version: ${TRURL_VERSION}"
    echo "libc: ${LIBC}"
    echo "qbt musl cross make version: ${QBT_MUSL_CROSS_MAKE_VERSION}"

    . /etc/os-release;  # get the ID variable
    mkdir -p "${RELEASE_DIR}/release/bin/"
}

install_packages_alpine() {
    apk update;
    apk upgrade;
    apk add \
        build-base clang automake cmake autoconf libtool binutils linux-headers \
        curl wget git jq xz grep sed groff gnupg perl python3 \
        ca-certificates ca-certificates-bundle \
        cunit-dev \
        zlib-static zlib-dev \
        libunistring-static libunistring-dev \
        libidn2-static libidn2-dev \
        libpsl-static libpsl-dev \
        zstd-static zstd-dev;
}

install_packages_debian() {
    export DEBIAN_FRONTEND=noninteractive;
    apt-get update -y > /dev/null;
    apt-get install -y apt-utils > /dev/null;
    apt-get upgrade -y > /dev/null;
    apt-get install -y automake cmake autoconf libtool binutils pkg-config \
        curl wget git jq xz-utils patch grep sed groff gnupg libcunit1-dev libgpg-error-dev;
    available_clang=$(apt-cache search clang | grep -E '^clang-[0-9]+ ' | awk '{print $1}' | sort -V | tail -n 1)
    if [ -n "${available_clang}" ]; then
        apt-get install -y "${available_clang}";
        CLANG_VERSION=$(echo "${available_clang}" | cut -d- -f2);
    else
        apt-get install -y clang;
    fi
}

install_packages() {
    case "${ID}" in
        debian|ubuntu|devuan)
            install_packages_debian ;;
        alpine)
            install_packages_alpine ;;
        *)
            echo "Unsupported distribution: ${ID}";
            exit 1 ;;
    esac
}

install_cross_compile() {
    echo "Installing cross compile toolchain, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    change_dir;
    local url arch_alt

    if [ ! -f "github-qbt-musl-cross-make.json" ]; then
        # GitHub API has a limit of 60 requests per hour, cache the results.
        # if the variable is set, get the specific version
        if [ -n "${QBT_MUSL_CROSS_MAKE_VERSION}" ]; then
            curl --retry 5 --retry-max-time 120 -s \
                "https://api.github.com/repos/userdocs/qbt-musl-cross-make/releases/tags/${QBT_MUSL_CROSS_MAKE_VERSION}" \
                -o "github-qbt-musl-cross-make.json"
        else
            curl --retry 5 --retry-max-time 120 -s \
                "https://api.github.com/repos/userdocs/qbt-musl-cross-make/releases" \
                -o "github-qbt-musl-cross-make.json"
        fi
    fi

    case "${ARCH}" in
        armv7)
            arch_alt=armv7l ;;
        armv5)
            arch_alt=arm ;;
        *)
            arch_alt=${ARCH} ;;
    esac

    browser_download_url=$(jq -r '.' "github-qbt-musl-cross-make.json" \
        | grep browser_download_url \
        | grep -i "${ARCH_HOST}-${arch_alt}-" \
        | head -1)
    url=$(printf "%s" "${browser_download_url}" | awk '{print $2}' | sed 's/"//g')
    download_and_extract "${url}"

    ln -s "${DIR}/${SOURCE_DIR}/${SOURCE_DIR}" "/${SOURCE_DIR}"
    export CC="${DIR}/${SOURCE_DIR}/bin/${SOURCE_DIR}-cc" \
           CXX="${DIR}/${SOURCE_DIR}/bin/${SOURCE_DIR}-c++" \
           CFLAGS="-O3 -Wno-error=unknown-pragmas -Wno-error=sign-compare -Wno-error=cast-align -Wno-maybe-uninitialized -Wno-error=null-dereference" \
           STRIP="${DIR}/${SOURCE_DIR}/bin/${SOURCE_DIR}-strip" \
           PATH="${DIR}/${SOURCE_DIR}/bin":"${DIR}/${SOURCE_DIR}/${SOURCE_DIR}/bin":"$PATH"
}

install_cross_compile_debian() {
    echo "Installing cross compile toolchain, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local arch_compiler c_lib arch_name
    arch_compiler=${ARCH}
    c_lib=gnu
    arch_name=${ARCH}

    case "${ARCH}" in
    	armv5)
            arch_compiler=arm
            c_lib=gnueabi
            arch_name=arm
            ;;
        armv7l|armv7)
            arch_compiler=arm
            c_lib=gnueabihf
            arch_name=arm
            ;;
        mips64|mips64el)
            c_lib=gnuabi64
            ;;
        x86_64)
            arch_name=x86-64
            ;;
    esac

    apt install -y "gcc-${arch_name}-linux-${c_lib}" \
                   "g++-${arch_name}-linux-${c_lib}" \
                   "binutils-${arch_name}-linux-${c_lib}";

    if [ -z "${CLANG_VERSION}" ]; then
        export CC="clang -target ${arch_compiler}-linux-${c_lib}" \
               CXX="clang++ -target ${arch_compiler}-linux-${c_lib}"
    else
        export CC="clang-${CLANG_VERSION} -target ${arch_compiler}-linux-${c_lib}" \
               CXX="clang++-${CLANG_VERSION} -target ${arch_compiler}-linux-${c_lib}"
    fi

    export LD="/usr/bin/${arch_compiler}-linux-${c_lib}-ld" \
           STRIP="/usr/bin/${arch_compiler}-linux-${c_lib}-strip" \
           CFLAGS="-O3" \
           LDFLAGS="--ld-path=/usr/bin/${arch_compiler}-linux-${c_lib}-ld ${LDFLAGS}";
}

install_qemu() {
    local qemu_arch=$1
    echo "Installing QEMU ${qemu_arch}, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"

    case "${ID}" in
        debian|ubuntu|devuan)
            apt-get install -y qemu-user-static > /dev/null ;;
        alpine)
            apk add "qemu-${qemu_arch}" ;;
    esac
}

arch_variants() {
    echo "Setting up the ARCH and OpenSSL arch, Arch: ${ARCH}"
    local qemu_arch

    export PREFIX="${DIR}/curl-${ARCH}"
    export PKG_CONFIG_PATH="${PREFIX}/lib/pkgconfig:${PREFIX}/lib64/pkgconfig"
    export PKG_CONFIG="pkg-config --static";

    echo "Architecture: ${ARCH}"
    echo "Prefix directory: ${PREFIX}"

    EC_NISTP_64_GCC_128=""
    OPENSSL_ARCH=""

    case "${ARCH}" in
        x86_64)         qemu_arch="x86_64"
                        EC_NISTP_64_GCC_128="enable-ec_nistp_64_gcc_128"
                        if [ "${ID}" = "alpine" ] && [ "${ARCH}" != "${ARCH_HOST}" ] || [ "${LIBC}" = "musl" ]; then
                            OPENSSL_ARCH="linux-x86_64";
                        else
                            OPENSSL_ARCH="linux-x86_64-clang";
                        fi ;;
        aarch64)        qemu_arch="aarch64"
                        EC_NISTP_64_GCC_128="enable-ec_nistp_64_gcc_128"
                        OPENSSL_ARCH="linux-aarch64" ;;
        armv5)          qemu_arch="arm"
                        OPENSSL_ARCH="linux-armv4" ;;
        armv7*|armv6)   qemu_arch="arm"
                        OPENSSL_ARCH="linux-armv4" ;;
        i686)           qemu_arch="i386"
                        OPENSSL_ARCH="linux-x86" ;;
        riscv64)        qemu_arch="riscv64"
                        EC_NISTP_64_GCC_128="enable-ec_nistp_64_gcc_128"
                        OPENSSL_ARCH="linux64-riscv64" ;;
        s390x)          qemu_arch="s390x"
                        OPENSSL_ARCH="linux64-s390x" ;;
        mips64)         qemu_arch="mips64"
                        OPENSSL_ARCH="linux64-mips64" ;;
        mips64el)       qemu_arch="mips64el"
                        OPENSSL_ARCH="linux64-mips64" ;;
        mips)           qemu_arch="mips"
                        OPENSSL_ARCH="linux-mips32" ;;
        mipsel)         qemu_arch="mipsel"
                        OPENSSL_ARCH="linux-mips32" ;;
        powerpc64le)    qemu_arch="ppc64le"
                        OPENSSL_ARCH="linux-ppc64le" ;;
        powerpc)        qemu_arch="ppc"
                        OPENSSL_ARCH="linux-ppc" ;;
        loongarch64)    qemu_arch="loongarch64"
                        OPENSSL_ARCH="linux64-loongarch64" ;;
    esac

    unset LD STRIP LDFLAGS
    TARGET="${ARCH}-pc-linux-gnu"
    export LDFLAGS="-L${PREFIX}/lib -L${PREFIX}/lib64";
    libc_flag="-glibc";

    if [ "${ARCH}" != "${ARCH_HOST}" ] || [ "${LIBC}" = "musl" ]; then
        # If the architecture is not the same as the host, or it is Alpine, then cross compile
        install_qemu "${qemu_arch}";

        if [ "${LIBC}" = "musl" ] || [ "${ID}" = "alpine" ]; then
            # Alpine does not have a GCC cross-compile toolchain.
            # Therefore, musl-cross-make is used for compilation.
            install_cross_compile;
            libc_flag="-musl";
        else
            # Uses Clang for default cross-compilation
            install_cross_compile_debian;
        fi
    else
        # If the architecture is the same as the host, no need to cross compile
        if [ -z "${CLANG_VERSION}" ]; then
            export CC=clang CXX=clang++
        else
            export CC="clang-${CLANG_VERSION}" CXX="clang++-${CLANG_VERSION}"
        fi
        export CFLAGS="-O3"
    fi

    # In a static glibc binary iconv_open() dlopen()s the host's gconv modules (and with them the
    # host's libc.so.6) for every charset but a few built-in ones. With another glibc version on the
    # host that fails or crashes, e.g. IDN hostnames under an ISO-8859-1 locale. Build the IDN
    # libraries without iconv for glibc: UTF-8 input keeps working, other locale charsets fail
    # cleanly. musl has iconv built in.
    no_iconv=""
    if [ "${libc_flag}" = "-glibc" ]; then
        no_iconv="am_cv_func_iconv=no"
    fi
}

build_flags() {
    # Hardening flags for every library and for curl:
    #  - stack protector for functions with local arrays or address-taken locals;
    #  - x86: CET (IBT + shadow stack) markers; aarch64: PAC return addresses and BTI landing pads.
    #    Both are no-ops on CPUs without the feature, and the linker drops the CET/BTI property
    #    note when an input object lacks it (e.g. musl's libc.a), so nothing is enforced then;
    #  - glibc: _FORTIFY_SOURCE=3 (musl has no fortified headers).
    local hardening
    hardening="-fstack-protector-strong"
    case "${ARCH}" in
        x86_64|i686) hardening="${hardening} -fcf-protection=full" ;;
        aarch64)     hardening="${hardening} -mbranch-protection=standard" ;;
    esac
    if [ "${libc_flag}" = "-glibc" ]; then
        hardening="${hardening} -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=3"
    fi
    export CFLAGS="${CFLAGS} ${hardening}"

    # Static PIE, so the kernel loads the program at a random address (ASLR). musl-cross-make
    # already links static-pie; build the glibc binary the same way when the C library ships the
    # static-pie start file rcrt1.o for this arch.
    if [ "${libc_flag}" = "-glibc" ]; then
        case "$(${CC} -print-file-name=rcrt1.o)" in
            /*) export CFLAGS="${CFLAGS} -fPIE" LDFLAGS="${LDFLAGS} -static-pie" ;;
        esac
    fi

    # Pack the relative relocations of the static PIE into DT_RELR (musl >= 1.2.4, glibc >= 2.36,
    # binutils >= 2.38): the aarch64 musl binary carried 738 KB of RELA relocations, all of them
    # applied at every start. A non-PIE link ignores the option.
    # Only add it when the linker takes it silently: ld for e.g. powerpc, mips and armv7 ignores it
    # with a warning, and libtool's "static flag -static works" check fails on any linker output
    # that a plain link does not print. On powerpc (whose plain link prints "skipping incompatible
    # libgcc_s.so.1") libtool then dropped -all-static and linked curl dynamically.
    if _ldflag_silent "-Wl,-z,pack-relative-relocs"; then
        export LDFLAGS="${LDFLAGS} -Wl,-z,pack-relative-relocs"
    else
        echo "Linker for ${ARCH} does not support -z pack-relative-relocs, not using it"
    fi
}

_ldflag_silent() {
    # Return 0 if linking a test program with the flag $1 succeeds and prints exactly what the same
    # link without it prints, the way libtool judges linker flags.
    local flag tmp_dir out_plain out_flag result
    flag=$1
    tmp_dir=$(mktemp -d)
    printf 'int main(void) { return 0; }\n' > "${tmp_dir}/conftest.c"
    result=1
    if out_plain=$(${CC} ${CFLAGS} ${LDFLAGS} "${tmp_dir}/conftest.c" -o "${tmp_dir}/conftest" 2>&1) \
        && out_flag=$(${CC} ${CFLAGS} ${LDFLAGS} "${flag}" "${tmp_dir}/conftest.c" -o "${tmp_dir}/conftest" 2>&1) \
        && [ "${out_plain}" = "${out_flag}" ]; then
        result=0
    fi
    rm -rf "${tmp_dir}"
    return ${result}
}

_assert_static() {
    # Fail the build if $1 needs a program interpreter or shared libraries. libtool silently links
    # dynamically when its configure check decides that -static does not work.
    local bin
    bin=$1
    if readelf -lW "${bin}" | grep -q 'Requesting program interpreter' \
        || readelf -dW "${bin}" 2>/dev/null | grep -q '(NEEDED)'; then
        echo "ERROR. ${bin} is not statically linked:"
        readelf -lW "${bin}" | grep 'Requesting program interpreter' || true
        readelf -dW "${bin}" | grep '(NEEDED)' || true
        exit 1
    fi
}

_get_github() {
    local repo release_file auth_header status_code per_page found
    repo=$1
    release_file="github-${repo#*/}.json"
    found=0

    # GitHub API has a limit of 60 requests per hour, cache the results.
    echo "Downloading ${repo} releases from GitHub"

    # get token from github settings
    auth_header=""
    set +o xtrace
    if [ -n "${TOKEN_READ:-}" ]; then
        auth_header="token ${TOKEN_READ}"
    fi

    # GitHub randomly returns an empty array with status 200 for repos that do have releases,
    # retry a few times with different page sizes.
    for per_page in 100 50 30 100 50 30; do
        echo "URL: https://api.github.com/repos/${repo}/releases?per_page=${per_page}"
        status_code=$(curl --retry 5 --retry-max-time 120 "https://api.github.com/repos/${repo}/releases?per_page=${per_page}" \
            -w "%{http_code}" \
            -o "${release_file}" \
            -H "Authorization: ${auth_header}" \
            -s -L --compressed)
        if [ "${status_code}" -eq 200 ] && jq -e 'type == "array" and length > 0' "${release_file}" > /dev/null 2>&1; then
            found=1
            break
        fi
        sleep 2
    done

    if [ "${found}" = "0" ]; then
        # the latest release endpoint is not affected, use it as a single-element release list
        echo "URL: https://api.github.com/repos/${repo}/releases/latest"
        status_code=$(curl --retry 5 --retry-max-time 120 "https://api.github.com/repos/${repo}/releases/latest" \
            -w "%{http_code}" \
            -o "${release_file}" \
            -H "Authorization: ${auth_header}" \
            -s -L --compressed)
        if [ "${status_code}" -eq 200 ] && jq -e '.tag_name' "${release_file}" > /dev/null 2>&1; then
            jq '[.]' "${release_file}" > "${release_file}.tmp" && mv -f "${release_file}.tmp" "${release_file}"
            found=1
        fi
    fi

    set -o xtrace
    if [ "${found}" = "0" ]; then
        echo "The release of ${repo} is empty, download tags instead."
        set +o xtrace
        status_code=$(curl --retry 5 --retry-max-time 120 "https://api.github.com/repos/${repo}/tags?per_page=100" \
            -w "%{http_code}" \
            -o "${release_file}" \
            -H "Authorization: ${auth_header}" \
            -s -L --compressed)
        set -o xtrace
    fi
    auth_header=""

    if [ "${status_code}" -ne 200 ]; then
        echo "ERROR. Failed to download ${repo} releases from GitHub, status code: ${status_code}"
        cat "${release_file}"
        exit 1
    fi
}

_github_urlencode() {
    jq -nr --arg value "$1" '$value | @uri'
}

_get_github_release_by_tag() {
    local repo tag release_file auth_header status_code encoded_tag xtrace_enabled
    repo=$1
    tag=$2
    release_file=$3
    encoded_tag=$(_github_urlencode "${tag}")

    auth_header=""
    case $- in
        *x*) xtrace_enabled=1 ;;
        *) xtrace_enabled=0 ;;
    esac

    set +o xtrace
    if [ -n "${TOKEN_READ:-}" ]; then
        auth_header="token ${TOKEN_READ}"
    fi

    status_code=$(curl --retry 5 --retry-max-time 120 "https://api.github.com/repos/${repo}/releases/tags/${encoded_tag}" \
        -w "%{http_code}" \
        -o "${release_file}" \
        -H "Authorization: ${auth_header}" \
        -s -L --compressed)

    auth_header=""
    [ "${xtrace_enabled}" = "1" ] && set -o xtrace

    if [ "${status_code}" -eq 200 ] 2>/dev/null; then
        return 0
    fi
    return 1
}

_github_tag_candidates() {
    local repo version bare_version project underscored_version
    repo=$1
    version=$2
    project=${repo#*/}
    bare_version=${version#v}
    underscored_version=$(printf "%s" "${bare_version}" | tr '.' '_')

    printf "%s\n" "${version}"
    printf "%s\n" "${bare_version}"
    printf "v%s\n" "${bare_version}"
    printf "%s-%s\n" "${project}" "${bare_version}"
    printf "%s-%s\n" "${project}" "${underscored_version}"

    case "${repo}" in
        curl/curl)
            printf "curl-%s\n" "${underscored_version}" ;;
        c-ares/c-ares)
            printf "cares-%s\n" "${underscored_version}" ;;
        openssl/openssl)
            printf "openssl-%s\n" "${bare_version}"
            printf "OpenSSL_%s\n" "${underscored_version}" ;;
    esac
}

_github_select_release_by_tag() {
    local release_file tag
    release_file=$1
    tag=$2

    jq -c -r --arg tag "${tag}" '
        if type == "array" then
            ([.[] | select((.tag_name // .name // "") == $tag) | select((.draft // false) == false)][0] // empty)
        else
            empty
        end
    ' "${release_file}"
}

_github_select_latest_release() {
    local release_file
    release_file=$1

    jq -c -r '
        if type == "array" then
            ([.[] | select(((.draft // false) | not) and ((.prerelease // false) | not))][0])
            // ([.[] | select((.draft // false) | not)][0])
            // .[0]
            // empty
        else
            empty
        end
    ' "${release_file}"
}

_github_select_release_by_version() {
    local release_file version
    release_file=$1
    version=$2

    jq -c -r --arg version "${version}" '
        def version_key:
            tostring
            | ascii_downcase
            | . as $source
            | (if ($source | test("^v?[0-9]+([._-][0-9]+)+[a-z0-9._-]*$")) then
                   $source
               else
                   (try ($source | capture("^.*?[^0-9a-z]v?(?<v>[0-9]+([._-][0-9]+)+[a-z0-9._-]*)").v) catch "")
               end)
            | sub("^v"; "")
            | gsub("[_-]"; ".")
            | gsub("[^0-9a-z.]+"; ".")
            | gsub("\\.+"; ".")
            | sub("^\\."; "")
            | sub("\\.$"; "");

        ($version | version_key) as $wanted
        | [
            .[]
            | select((.draft // false) == false)
            | {
                release: .,
                tag_version: ((.tag_name // .name // "") | version_key),
                name_version: ((.name // "") | version_key)
              }
            | select(.tag_version == $wanted or .name_version == $wanted)
          ] as $matches
        | if ($matches | length) == 1 then
              $matches[0].release
          elif ($matches | length) > 1 then
              error("ambiguous GitHub release version: " + $version)
          else
              empty
          end
    ' "${release_file}"
}

_github_select_asset_url() {
    local release_file project version
    release_file=$1
    project=$2
    version=$3

    jq -r --arg project "${project}" --arg version "${version}" '
        def name_key:
            tostring
            | ascii_downcase
            | gsub("[_-]"; ".")
            | gsub("[^0-9a-z.]+"; ".")
            | gsub("\\.+"; ".")
            | sub("^\\."; "")
            | sub("\\.$"; "");

        def version_key:
            tostring
            | ascii_downcase
            | . as $source
            | (if ($source | test("^v?[0-9]+([._-][0-9]+)+[a-z0-9._-]*$")) then
                   $source
               else
                   (try ($source | capture("^.*?[^0-9a-z]v?(?<v>[0-9]+([._-][0-9]+)+[a-z0-9._-]*)").v) catch "")
               end)
            | sub("^v"; "")
            | gsub("[_-]"; ".")
            | gsub("[^0-9a-z.]+"; ".")
            | gsub("\\.+"; ".")
            | sub("^\\."; "")
            | sub("\\.$"; "");

        def ext_score:
            if test("\\.tar\\.xz$"; "i") then 0
            elif test("\\.tar\\.gz$"; "i") then 1
            elif test("\\.tar\\.bz2$"; "i") then 2
            elif test("\\.tgz$"; "i") then 3
            else 99 end;

        ($project | name_key) as $project_key
        | ($version | if . == "" then "" else version_key end) as $version_key
        | [
            .assets[]?
            | select((.state // "uploaded") == "uploaded")
            | select(.browser_download_url != null)
            | select(.name | test("\\.(tar\\.xz|tar\\.gz|tar\\.bz2|tgz)$"; "i"))
            | {
                url: .browser_download_url,
                version_score: (if $version_key == "" or (.name | name_key | contains($version_key)) then 0 else 1 end),
                project_score: (if (.name | name_key | contains($project_key)) then 0 else 1 end),
                ext_score: (.name | ext_score)
              }
          ]
        | sort_by(.version_score, .project_score, .ext_score)
        | .[0].url // empty
    ' "${release_file}"
}

url_from_github() {
    local url repo version tag_name release_file project tag release_json found
    repo=$1
    version=$2
    release_file="github-${repo#*/}.json"
    project=${repo#*/}
    found=0

    rm -f /tmp/tmp_release.json

    if [ -n "${version}" ]; then
        if [ -f "${release_file}" ]; then
            for tag in $(_github_tag_candidates "${repo}" "${version}"); do
                _github_select_release_by_tag "${release_file}" "${tag}" > /tmp/tmp_release.json
                release_json=$(cat /tmp/tmp_release.json)
                if [ "${release_json}" != "null" ] && [ -n "${release_json}" ]; then
                    found=1
                    break
                fi
            done
        fi

        if [ "${found}" = "0" ] && [ -f "${release_file}" ]; then
            if ! _github_select_release_by_version "${release_file}" "${version}" > /tmp/tmp_release.json; then
                echo "ERROR. Ambiguous ${version} from ${repo} of GitHub"
                exit 1
            fi
            release_json=$(cat /tmp/tmp_release.json)
            if [ "${release_json}" != "null" ] && [ -n "${release_json}" ]; then
                found=1
            fi
        fi

        if [ "${found}" = "0" ]; then
            for tag in $(_github_tag_candidates "${repo}" "${version}"); do
                if _get_github_release_by_tag "${repo}" "${tag}" /tmp/tmp_release.json; then
                    found=1
                    break
                fi
            done
        fi

        if [ "${found}" = "0" ]; then
            if [ ! -f "${release_file}" ]; then
                _get_github "${repo}"
            fi
            if ! _github_select_release_by_version "${release_file}" "${version}" > /tmp/tmp_release.json; then
                echo "ERROR. Ambiguous ${version} from ${repo} of GitHub"
                exit 1
            fi
        fi
    else
        if [ ! -f "${release_file}" ]; then
            _get_github "${repo}"
        fi
        _github_select_latest_release "${release_file}" > /tmp/tmp_release.json
    fi

    release_json=$(cat /tmp/tmp_release.json)
    if [ "${release_json}" = "null" ] || [ -z "${release_json}" ]; then
        echo "ERROR. Failed to get the ${version:-latest} from ${repo} of GitHub"
        exit 1
    fi

    url=$(_github_select_asset_url /tmp/tmp_release.json "${project}" "${version}")

    if [ -z "${url}" ]; then
        tag_name=$(jq -r '.tag_name // .name // empty' /tmp/tmp_release.json | head -1)
        # get from "Source Code" of releases
        if [ "${tag_name}" = "null" ] || [ "${tag_name}" = "" ]; then
            echo "ERROR. Failed to get the ${version:-latest} from ${repo} of GitHub"
            exit 1
        fi
        url="https://github.com/${repo}/archive/refs/tags/${tag_name}.tar.gz"
    fi

    rm -f /tmp/tmp_release.json;
    URL="${url}"
}

_set_openssl_version_from_url() {
    local url candidate version
    url=$1

    [ -n "${OPENSSL_VERSION}" ] && return

    candidate=$(printf "%s" "${url%%\?*}" \
        | sed -E 's#/$##; s#^.*/##; s/\.(tar\.(xz|gz|bz2)|tgz|zip)$//; s/^[Oo]pen[Ss][Ss][Ll][-_]//; s/^[Oo]pen[Ss][Ss][Ll][-_]//; s/^[Vv]//' \
        | tr '_' '.')
    version=$(printf "%s" "${candidate}" | sed -n -E 's/^([0-9]+(\.[0-9]+)+[A-Za-z0-9._-]*).*/\1/p')

    if [ -n "${version}" ]; then
        OPENSSL_VERSION="${version}"
        export OPENSSL_VERSION
        echo "Resolved OpenSSL version: ${OPENSSL_VERSION}"
    else
        echo "WARNING. Failed to resolve OpenSSL version from URL: ${url}"
    fi
}

download_and_extract() {
    # $1 is the URL, further arguments are mirrors of the same file, tried in turn if a download fails.
    echo "Downloading $1"
    local url downloaded

    url="$1"
    FILENAME=${url##*/}

    if [ ! -f "${FILENAME}" ]; then
        downloaded=""
        for url in "$@"; do
            # wget treats "Network is unreachable" (e.g. IPv4 timed out, then no IPv6 route on GitHub runners)
            # and refused connections as fatal unless --retry-connrefused is given, and it does not retry
            # HTTP 5xx errors (except 504) unless asked to. Keep the timeouts short so a dead mirror fails fast.
            if wget -c --no-verbose --content-disposition \
                    --tries=3 --waitretry=10 --dns-timeout=30 --connect-timeout=30 --read-timeout=60 \
                    --retry-connrefused --retry-on-host-error --retry-on-http-error=429,500,502,503 \
                    "${url}"; then
                downloaded="${url}"
                break
            fi
            echo "Failed to download ${url}"
        done
        if [ -z "${downloaded}" ]; then
            echo "Could not download $1 from any mirror"
            return 1
        fi

        FILENAME=$(curl --retry 5 --retry-max-time 120 -sIL "${url}" | \
            sed -n -e 's/^Content-Disposition:.*filename=//ip' | \
            tail -1 | sed 's/\r//g; s/\n//g; s/\"//g' | grep -oP '[\x20-\x7E]+' || true)
        if [ "${FILENAME}" = "" ]; then
            FILENAME=${url##*/}
        fi

        echo "Downloaded ${FILENAME}"
    else
        echo "Already downloaded ${FILENAME}"
    fi

    # If the file is a tarball, extract it
    if expr "${FILENAME}" : '.*\.\(tar\.xz\|tar\.gz\|tar\.bz2\|tgz\)$' > /dev/null; then
        # SOURCE_DIR=$(echo "${FILENAME}" | sed -E "s/\.tar\.(xz|bz2|gz)//g" | sed 's/\.tgz//g')
        SOURCE_DIR=$(tar -tf "${FILENAME}" | head -n 1 | cut -d'/' -f1)
        [ -d "${SOURCE_DIR}" ] && rm -rf "${SOURCE_DIR}"
        tar -axf "${FILENAME}"
        cd "${SOURCE_DIR}"
    fi
}

change_dir() {
    mkdir -p "${DIR}";
    cd "${DIR}";
}

_copy_license() {
    # $1: original file name; $2: target file name
    mkdir -p "${PREFIX}/licenses/";
    cp -p "${1}" "${PREFIX}/licenses/${2}";
}

prepare_cacert() {
    echo "Preparing CA certificate bundle" | tee "${RELEASE_DIR}/running"
    export CACERT_FILE="${DIR}/cacert.pem"
    export CACERT_LICENSE_FILE="${DIR}/cacert.pem.LICENSE"
    mkdir -p "${DIR}"

    if [ ! -s "${CACERT_FILE}" ]; then
        (
            cd "${DIR}" &&
            curl --retry 5 --retry-max-time 120 -o cacert.pem https://curl.se/ca/cacert.pem &&
            curl --retry 5 --retry-max-time 120 -o cacert.pem.sha256 https://curl.se/ca/cacert.pem.sha256 &&
            sha256sum -c cacert.pem.sha256
        )
    fi

    if [ ! -s "${CACERT_LICENSE_FILE}" ]; then
        curl --retry 5 --retry-max-time 120 -o "${CACERT_LICENSE_FILE}" https://www.mozilla.org/media/MPL/2.0/index.txt
    fi

    mkdir -p "${RELEASE_DIR}/release"
    if [ ! -f "${RELEASE_DIR}/release/cacert.pem" ]; then
        cp -pf "${CACERT_FILE}" "${RELEASE_DIR}/release/cacert.pem"
    fi
}

compile_zlib() {
    echo "Compiling zlib, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url
    change_dir;

    url_from_github madler/zlib "${ZLIB_VERSION}"
    url="${URL}"
    download_and_extract "${url}"

    cflags="${CFLAGS}"
    if [ "${ARCH}" = "s390x" ]; then
        # enable vector support for s390x
        cflags="${cflags} -mvx -march=z13"
        if [ "${LIBC}" = "musl" ]; then
            # ensure compatibility with musl
            cflags="${cflags} -DHWCAP_S390_VX=HWCAP_S390_VXRS"
        else
            cflags="${cflags} -fzvector"
        fi
    fi

    CFLAGS="${cflags}" \
    ./configure --prefix="${PREFIX}" --static;
    make -j "$(nproc)";
    make install;

    _copy_license LICENSE zlib;
}

compile_zlib_ng() {
    echo "Compiling zlib-ng, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url
    change_dir;

    url_from_github zlib-ng/zlib-ng "${ZLIB_NG_VERSION}"
    url="${URL}"
    download_and_extract "${url}"

    mkdir -p out
    cd out/

    # curl only supports the zlib API, so build zlib-ng in zlib compatible mode (ZLIB_COMPAT),
    # which installs libz.a, zlib.h and zlib.pc as a drop-in replacement for zlib.
    # The target architecture is detected from the compiler (CMAKE_SYSTEM_PROCESSOR is the fallback),
    # SIMD code paths are selected at runtime.
    cmake -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="${PREFIX}" -DCMAKE_INSTALL_LIBDIR=lib \
        -DCMAKE_SYSTEM_PROCESSOR="${ARCH}" -DBUILD_SHARED_LIBS=OFF -DZLIB_COMPAT=ON -DBUILD_TESTING=OFF \
        -DWITH_NATIVE_INSTRUCTIONS=OFF -DWITH_RUNTIME_CPU_DETECTION=ON ..;
    cmake --build . --config Release --target install;

    _copy_license ../LICENSE.md zlib-ng;
}

compile_libunistring() {
    echo "Compiling libunistring, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local gnu_path
    change_dir;

    [ -z "${LIBUNISTRING_VERSION}" ] && LIBUNISTRING_VERSION="latest"
    gnu_path="libunistring/libunistring-${LIBUNISTRING_VERSION}.tar.xz"
    download_and_extract "https://mirrors.kernel.org/gnu/${gnu_path}" "https://ftp.gnu.org/gnu/${gnu_path}" \
        "https://ftpmirror.gnu.org/${gnu_path}"

    ./configure --host "${TARGET}" --prefix="${PREFIX}" --disable-rpath --disable-shared \
        --disable-dependency-tracking --enable-year2038 "${no_iconv}";
    make -C lib -j "$(nproc)";  # # use `-C lib` to skip tests for musl libc
    make -C lib install;

    _copy_license COPYING libunistring;
}

compile_libidn2() {
    echo "Compiling libidn2, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local gnu_path
    change_dir;

    [ -z "${LIBIDN2_VERSION}" ] && LIBIDN2_VERSION="latest"
    gnu_path="libidn/libidn2-${LIBIDN2_VERSION}.tar.gz"
    download_and_extract "https://mirrors.kernel.org/gnu/${gnu_path}" "https://ftp.gnu.org/gnu/${gnu_path}" \
        "https://ftpmirror.gnu.org/${gnu_path}"

    LDFLAGS="${LDFLAGS} --static" \
    ./configure \
        --host "${TARGET}" \
        --with-libunistring-prefix="${PREFIX}" \
        --prefix="${PREFIX}" \
        --disable-shared "${no_iconv}";
    make -j "$(nproc)";
    make install;

    _copy_license COPYING libidn2;
}

compile_libpsl() {
    echo "Compiling libpsl, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url
    change_dir;

    url_from_github rockdaboot/libpsl "${LIBPSL_VERSION}"
    url="${URL}"
    download_and_extract "${url}"

    LDFLAGS="${LDFLAGS} --static" \
      ./configure --host="${TARGET}" --prefix="${PREFIX}" \
        --enable-static --enable-shared=no --enable-builtin --disable-runtime "${no_iconv}";

    make -j "$(nproc)" LDFLAGS="-static -all-static -Wl,-s ${LDFLAGS}";
    make install;

    _copy_license LICENSE libpsl;
}

compile_ares() {
    echo "Compiling c-ares, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url
    change_dir;

    url_from_github c-ares/c-ares "${ARES_VERSION}"
    url="${URL}"
    download_and_extract "${url}"

    ./configure --host="${TARGET}" --prefix="${PREFIX}" --enable-static --disable-shared;
    make -j "$(nproc)";
    make install;

    _copy_license LICENSE.md c-ares;
}

compile_tls() {
    echo "Compiling ${TLS_LIB}, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url ssl3 no_hw_padlock no_pie_tests_asm cflags
    change_dir;

    if [ "${OPENSSL_VERSION}" = "dev" ] && [ -n "${OPENSSL_BRANCH}" ]; then
        if [ -d "openssl-dev" ]; then
            cd openssl-dev;
            make clean || true;
            git fetch origin "${OPENSSL_BRANCH}";
            git checkout "${OPENSSL_BRANCH}";
            git pull origin "${OPENSSL_BRANCH}";
        else
            git clone --depth 1 -b "${OPENSSL_BRANCH}" https://github.com/openssl/openssl.git openssl-dev;
            cd openssl-dev;
        fi
    else
        url_from_github openssl/openssl "${OPENSSL_VERSION}"
        url="${URL}"
        download_and_extract "${url}"
        _set_openssl_version_from_url "${url}"
    fi

    # issues/83 VIA padlock
    # ssl3 is deprecated in 4.x
    major_ver="${OPENSSL_VERSION%%.*}"
    if [ "${OPENSSL_VERSION}" = "dev" ] || { [ "${major_ver}" -ge 4 ] 2>/dev/null; }; then
        ssl3=""
        no_hw_padlock=""
    else
        ssl3="enable-ssl3 enable-ssl3-method"
        case "${ARCH}" in
            x86_64|i686) no_hw_padlock="no-hw-padlock" ;;
            *) no_hw_padlock="" ;;
        esac
    fi

    # no-asm no-pie no-tests for i686 with musl libc
    # gcc 15 and musl have more strict security checks, so need to disable the i686 asm, uses pure C code,
    # it affects approximately 5% of performance.
    if [ "${ARCH}" = "i686" ] && [ "${LIBC}" = "musl" ]; then
        no_pie_tests_asm="no-pie no-tests no-asm"
    fi

    # Workaround: Force-disable C11 atomics to fix clang MIPS cross-compile bug
    cflags="${CFLAGS}"
    if [ "${ARCH}" = "mips" ] && [ "${LIBC}" != "musl" ]; then
        cflags="${CFLAGS} -D__STDC_NO_ATOMICS__"
    fi

    # clang's integrated assembler expands the "la" macro of OpenSSL's 32-bit MIPS assembly (PIC,
    # .cpload) into "lw reg, %got(sym)($gp)" only and drops the "addiu reg, reg, %lo(sym)" that GNU as
    # adds for local symbols. aes-mips.S and sha256-mips.S then read their tables from a wrong
    # address: AES and SHA-256 give wrong results and every TLS handshake fails ("bad decrypt"), or
    # crashes on mipsel. Assemble with GNU as (binutils-mips*-linux-gnu) instead.
    case "${ARCH}" in
        mips|mipsel)
            case "${CC}" in
                clang*) cflags="${cflags} -fno-integrated-as" ;;
            esac ;;
    esac

    # Pass --static (a compiler flag that ends up on every link line), but not -static: Configure
    # treats -static as "disable pic and threads", and no-pic makes it pick the non-PIC cast-586.S on
    # i686, which cannot be linked into a static PIE ("read-only segment has dynamic relocations").
    # Keep the rest of what -static implied: no-threads (the "threads" option given here before had
    # no effect; enabling threads needs libatomic on i686 at least) and no-module (built-in legacy
    # provider, no loadable modules such as test/p_test.so, which fails to link with --static).
    CFLAGS="${cflags}" \
    ./Configure \
        ${OPENSSL_ARCH} \
        -fPIC \
        --prefix="${PREFIX}" \
        --openssldir=/opt/static-curl/ssl \
        no-threads no-shared no-module \
        ${no_pie_tests_asm} \
        ${no_hw_padlock} \
        ${EC_NISTP_64_GCC_128} \
        enable-ktls \
        enable-tls1_3 \
        ${ssl3} \
        enable-des enable-rc4 \
        enable-weak-ssl-ciphers \
        --static;

    make -j "$(nproc)";
    make install_sw;

    _copy_license LICENSE.txt openssl;
}

compile_libssh2() {
    echo "Compiling libssh2, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"

    local url
    change_dir;

    url_from_github libssh2/libssh2 "${LIBSSH2_VERSION}"
    url="${URL}"
    download_and_extract "${url}"

    autoreconf -fi
    ./configure --host="${TARGET}" --prefix="${PREFIX}" --enable-static --enable-shared=no \
        --with-crypto=openssl --with-libssl-prefix="${PREFIX}" \
        --disable-examples-build;
    make -j "$(nproc)";
    make install;

    _copy_license COPYING libssh2;
}

compile_nghttp2() {
    echo "Compiling nghttp2, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url
    change_dir;

    url_from_github nghttp2/nghttp2 "${NGHTTP2_VERSION}"
    url="${URL}"
    download_and_extract "${url}"

    autoreconf -i --force
    ./configure --host="${TARGET}" --prefix="${PREFIX}" --enable-static --enable-http3 \
        --enable-lib-only --enable-shared=no;
    make -j "$(nproc)";
    make install;

    _copy_license COPYING nghttp2;
}

compile_ngtcp2() {
    echo "Compiling ngtcp2, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url
    change_dir;

    url_from_github ngtcp2/ngtcp2 "${NGTCP2_VERSION}"
    url="${URL}"
    download_and_extract "${url}"

    autoreconf -i --force
    ./configure --host="${TARGET}" --prefix="${PREFIX}" --enable-static --with-openssl="${PREFIX}" \
        --with-libnghttp3="${PREFIX}" --enable-lib-only --enable-shared=no;

    make -j "$(nproc)";
    make install;

    _copy_license COPYING ngtcp2;
}

compile_nghttp3() {
    echo "Compiling nghttp3, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url
    change_dir;

    url_from_github ngtcp2/nghttp3 "${NGHTTP3_VERSION}"
    url="${URL}"
    download_and_extract "${url}"

    autoreconf -i --force
    ./configure --host="${TARGET}" --prefix="${PREFIX}" --enable-static --enable-shared=no --enable-lib-only;
    make -j "$(nproc)";
    make install;

    _copy_license COPYING nghttp3;
}

compile_brotli() {
    echo "Compiling brotli, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url
    change_dir;

    url_from_github google/brotli "${BROTLI_VERSION}"
    url="${URL}"
    download_and_extract "${url}"

    # brotli 1.2.x uses __attribute__((model("small"))), which is not supported on loongarch64,
    # see https://github.com/google/brotli/commit/e230f474b87134e8c6c85b630084c612057f253e
    if [ "${ARCH}" = "loongarch64" ]; then
        sed -i 's/^#if BROTLI_GNUC_HAS_ATTRIBUTE(model, 3, 0, 3)$/#if 0/' c/common/platform.h;
    fi

    mkdir -p out
    cd out/

    cmake -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="${PREFIX}" -DBUILD_SHARED_LIBS=OFF \
        -DCMAKE_SYSTEM_PROCESSOR="${ARCH}" ..;
    cmake --build . --config Release --target install;

    _copy_license ../LICENSE brotli;
}

compile_zstd() {
    echo "Compiling zstd, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url
    change_dir;

    url_from_github facebook/zstd "${ZSTD_VERSION}"
    url="${URL}"
    download_and_extract "${url}"

    mkdir -p build/cmake/out/
    cd build/cmake/out/

    cmake -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="${PREFIX}" -DCMAKE_SYSTEM_PROCESSOR="${ARCH}" \
        -DZSTD_BUILD_STATIC=ON -DZSTD_BUILD_SHARED=OFF ..;
    cmake --build . --config Release --target install;

    _copy_license ../../../LICENSE zstd
    if [ ! -f "${PREFIX}/lib/libzstd.a" ]; then cp -f lib/libzstd.a "${PREFIX}/lib/libzstd.a"; fi
}

compile_mimalloc() {
    # musl's mallocng returns freed memory to the kernel eagerly, so a single HTTPS request makes
    # hundreds of mmap()/munmap() calls. Link mimalloc into the curl binary as a malloc override.
    # Set ENABLE_MIMALLOC=false to keep musl's malloc.
    if [ "${libc_flag}" != "-musl" ]; then
        return
    fi
    case "${ENABLE_MIMALLOC}" in
        false|0|no|off|n|N) return ;;
    esac

    echo "Compiling mimalloc, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url obj tag
    change_dir;

    # mimalloc attaches prebuilt binaries to its releases, build from the tag's source archive.
    url_from_github microsoft/mimalloc "${MIMALLOC_VERSION}"
    url="${URL}"
    tag=$(printf "%s" "${url}" | sed -n 's#^.*/releases/download/\([^/]*\)/.*$#\1#p')
    if [ -n "${tag}" ]; then
        url="https://github.com/microsoft/mimalloc/archive/refs/tags/${tag}.tar.gz"
    fi
    download_and_extract "${url}"

    # MI_OPT_ARCH=OFF: no -march=armv8.1-a, the binary must run on ARMv8.0 cores (e.g. Cortex-A53/A72).
    # MI_ALLOW_THP=OFF: no MADV_HUGEPAGE on the arena; with THP "always" it added 4 MiB RSS and
    # time to every short curl run (MIMALLOC_ALLOW_THP=1 turns it back on at runtime).
    mkdir -p out;
    cd out;
    cmake -DCMAKE_BUILD_TYPE=Release -DCMAKE_SYSTEM_PROCESSOR="${ARCH}" \
        -DMI_BUILD_SHARED=OFF -DMI_BUILD_STATIC=OFF -DMI_BUILD_OBJECT=ON -DMI_BUILD_TESTS=OFF \
        -DMI_OVERRIDE=ON -DMI_LIBC_MUSL=ON -DMI_OPT_ARCH=OFF -DMI_SECURE=OFF -DMI_ALLOW_THP=OFF ..;
    cmake --build . --config Release --target mimalloc-obj;

    obj=$(find . -name '*.o' -path '*mimalloc-obj*' | head -1)
    if [ -z "${obj}" ]; then
        echo "ERROR. mimalloc object file not found"
        exit 1
    fi
    mkdir -p "${DIR}/curl-bin-${ARCH}"
    cp -f "${obj}" "${DIR}/curl-bin-${ARCH}/mimalloc.o"

    _copy_license ../LICENSE mimalloc;
}

compile_memmove() {
    # musl's memmove() is plain C on every arch but x86. When the two buffers overlap and are not
    # aligned to each other it copies one byte at a time. OpenSSL hits exactly that case on every
    # TLS record: curl enables read-ahead, and tls_default_read_n() moves the rest of the read
    # buffer to its start, so on aarch64 more than half of the CPU of a download was spent there.
    # Link a memmove() into the curl binary that copies overlapping buffers in non-overlapping
    # memcpy() chunks instead. x86_64 and i686 use musl's assembly memmove and are skipped.
    if [ "${libc_flag}" != "-musl" ]; then
        return
    fi
    case "${ARCH}" in
        x86_64|i686) return ;;
    esac

    echo "Compiling memmove, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    mkdir -p "${DIR}/curl-bin-${ARCH}"
    cat > "${DIR}/curl-bin-${ARCH}/memmove.c" <<'EOF_MEMMOVE'
#include <stddef.h>
#include <string.h>

void *memmove(void *dest, const void *src, size_t n)
{
    unsigned char *d = dest;
    const unsigned char *s = src;
    size_t gap;

    if (d == s || n == 0)
        return dest;
    gap = d < s ? (size_t)(s - d) : (size_t)(d - s);
    if (gap >= n)
        return memcpy(d, s, n);
    if (gap < 32) {
        if (d < s)
            while (n--) *d++ = *s++;
        else
            while (n--) d[n] = s[n];
        return dest;
    }
    if (d < s) {
        while (n >= gap) {
            memcpy(d, s, gap);
            d += gap; s += gap; n -= gap;
        }
    } else {
        while (n >= gap) {
            n -= gap;
            memcpy(d + n, s + n, gap);
        }
    }
    if (n)
        memcpy(d, s, n);
    return dest;
}
EOF_MEMMOVE

    # -fno-builtin and -fno-tree-loop-distribute-patterns stop GCC from turning the byte loops
    # back into memmove() calls.
    ${CC} ${CFLAGS} -O2 -fPIC -fno-builtin -fno-tree-loop-distribute-patterns \
        -c "${DIR}/curl-bin-${ARCH}/memmove.c" -o "${DIR}/curl-bin-${ARCH}/memmove.o"
}

compile_trurl() {
    case "${ENABLE_TRURL}" in
        true|1|yes|on|y|Y)
            echo ;;
        *)
            return ;;
    esac

    echo "Compiling trurl, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url
    change_dir;

    url_from_github curl/trurl "${TRURL_VERSION}"
    url="${URL}"
    download_and_extract "${url}"

    export PATH=${PREFIX}/bin:$PATH

    LDFLAGS="-static -Wl,-s ${LDFLAGS}" make PREFIX="${PREFIX}";
    make install;

    if [ -f LICENSES/COPYING ]; then
        _copy_license LICENSES/COPYING trurl;
    elif [ -f LICENSES/curl.txt ]; then
        _copy_license LICENSES/curl.txt trurl;
    fi
}

apply_curl_patches() {
    # Apply the optional curl source patches named in CURL_PATCHES: fix names from patches/curl
    # separated by spaces, or "all". Empty (the default) builds the upstream source unchanged.
    # Run it in the root of the extracted curl source tree. See patches/README.md.
    local fixes fix fix_dir patch_file applied

    [ -n "${CURL_PATCHES}" ] || return 0
    if [ "${CURL_PATCHES}" = "all" ]; then
        fixes=$(cd "${PATCHES_DIR}/curl" && ls -d -- */ | tr -d '/')
    else
        fixes="${CURL_PATCHES}"
    fi

    for fix in ${fixes}; do
        fix_dir="${PATCHES_DIR}/curl/${fix}"
        if [ ! -d "${fix_dir}" ]; then
            echo "ERROR. Unknown curl patch ${fix}, see ${PATCHES_DIR}/curl"
            exit 1
        fi
        # The *.patch files of a fix are variants for different curl versions, use the first one
        # that applies. Fail if none does, so a requested fix is never silently left out.
        applied=""
        for patch_file in "${fix_dir}"/*.patch; do
            [ -f "${patch_file}" ] || continue
            if patch -p1 -N -f -s --dry-run < "${patch_file}" > /dev/null 2>&1; then
                echo "Applying curl patch ${fix}: $(basename "${patch_file}")"
                patch -p1 -N -f < "${patch_file}" || exit 1
                applied=1
                break
            fi
        done
        if [ -z "${applied}" ]; then
            echo "ERROR. No variant of curl patch ${fix} applies to this curl source, update ${fix_dir}"
            exit 1
        fi
    done
}

_curl_version_ge() {
    # Return 0 if CURL_VERSION >= $1, "dev" is treated as the newest version
    [ "${CURL_VERSION}" = "dev" ] && return 0
    [ "$(printf '%s\n' "$1" "${CURL_VERSION}" | sort -V | head -n1)" = "$1" ]
}

curl_config() {
    echo "Configuring curl, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local with_ech ac_cv_header_stdatomic_h enable_smb enable_ntlm enable_proxy_http3 enable_tls_srp enable_httpsig
    local ac_cv_func_getpwuid ac_cv_func_getpwuid_r

    if [ "${ARCH}" = "mips" ] && [ "${LIBC}" != "musl" ]; then
        ac_cv_header_stdatomic_h="ac_cv_header_stdatomic_h=no"
    fi

    # In a static glibc binary getpwuid()/getpwuid_r() go through NSS and dlopen() the host's
    # libnss_*.so and libc.so.6, which crashes when the host glibc differs (e.g. Fedora, non-root).
    # curl only uses them to find the home directory when curlrc, .netrc or .ssh/known_hosts is
    # not found under $CURL_HOME, $XDG_CONFIG_HOME or $HOME, so build the glibc binary without them.
    # musl reads /etc/passwd directly and keeps them.
    if [ "${libc_flag}" = "-glibc" ]; then
        ac_cv_func_getpwuid="ac_cv_func_getpwuid=no"
        ac_cv_func_getpwuid_r="ac_cv_func_getpwuid_r=no"
    fi

    # Resolve OpenSSL 4.x compatibility issues where API returns 'const' pointers.
    # These flags prevent "discarded-qualifiers" warnings from being treated as errors 
    # when -Werror is enabled.
    # - GCC: -Wno-error=discarded-qualifiers
    # - Clang: -Wno-error=incompatible-pointer-types-discards-qualifiers
    major_ver="${OPENSSL_VERSION%%.*}"
    if [ "${OPENSSL_VERSION}" = "dev" ] || { [ "${major_ver}" -ge 4 ] 2>/dev/null; }; then
        echo "OpenSSL 4.x detected, enabling ECH support"
        with_ech="--enable-ech"
        case "${CC}" in
            clang*)
                export CFLAGS="${CFLAGS} -Wno-error=incompatible-pointer-types-discards-qualifiers -Wno-error=cast-qual"
                ;;
            *)
                export CFLAGS="${CFLAGS} -Wno-error=discarded-qualifiers -Wno-error=cast-qual"
                ;;
        esac
    fi

    # CA certificates (--with-ca-* below): the curl tool loads the embedded bundle unless --cacert,
    # --capath, CURL_CA_BUNDLE, SSL_CERT_FILE or SSL_CERT_DIR is given, and libcurl adds the hashed
    # directory /etc/ssl/certs on top when it exists, so CAs installed on the system are trusted
    # too. configure only auto-detects a CA path/bundle for native builds, which made the x86_64
    # glibc binary differ from the cross-compiled ones, so set it explicitly. A CA bundle file is
    # never used next to the embedded bundle, so leave it out.

    # SMB support was removed in cURL 8.23.0, only enable it for older versions
    # https://github.com/curl/curl/pull/22652
    if _curl_version_ge 8.23.0; then
        echo "cURL version ${CURL_VERSION} has removed SMB support, disabling it"
    else
        enable_smb="--enable-smb"
    fi

    # NTLM support was removed in cURL 8.24.0, only enable it for older versions
    # https://github.com/curl/curl/pull/22933
    if _curl_version_ge 8.24.0; then
        echo "cURL version ${CURL_VERSION} has removed NTLM support, disabling it"
    else
        enable_ntlm="--enable-ntlm"
    fi

    # HTTP/3 proxy support was added in cURL 8.21.0, only enable it for newer versions
    if _curl_version_ge 8.21.0; then
        enable_proxy_http3="--enable-proxy-http3"
    fi

    # TLS-SRP support was removed in cURL 8.22.0, only enable it for older versions
    if ! _curl_version_ge 8.22.0; then
        enable_tls_srp="--enable-tls-srp"
    fi

    # HTTP Message Signatures (RFC 9421) support was added in cURL 8.22.0, only enable it for newer versions
    if _curl_version_ge 8.22.0; then
        enable_httpsig="--enable-httpsig"
    fi

    if [ ! -f configure ]; then
        autoreconf -fi;
    fi

    # Resolve every name with c-ares only; it reads /etc/hosts and /etc/resolv.conf by itself.
    # Adding --enable-threaded-resolver would make curl call the libc getaddrinfo() for A/AAAA
    # (c-ares would only do HTTPS RR). In a static glibc binary getaddrinfo() goes through NSS,
    # which dlopen()s the host's libnss_*.so and libc.so.6. On a host with another glibc version
    # that crashes, e.g. Fedora's nss-myhostname.
    ./configure \
        --host="${TARGET}" \
        --prefix="${PREFIX}" \
        --enable-static --disable-shared \
        --with-openssl --with-brotli --with-zstd \
        --with-nghttp2 --with-nghttp3 --with-ngtcp2 \
        --with-libidn2 --with-libssh2 \
        "${with_ech}" \
        "${ac_cv_header_stdatomic_h}" \
        "${ac_cv_func_getpwuid}" "${ac_cv_func_getpwuid_r}" \
        --enable-hsts --enable-mime --enable-cookies \
        --enable-http-auth --enable-manual \
        --enable-proxy "${enable_proxy_http3}" \
        --enable-file --enable-http \
        --enable-ftp --enable-telnet --enable-tftp \
        --enable-pop3 --enable-imap --enable-smtp \
        --enable-gopher --enable-mqtt "${enable_smb}" "${enable_ntlm}" \
        --enable-doh --enable-dateparse --enable-verbose \
        --enable-alt-svc --enable-websockets \
        --enable-ipv6 --enable-unix-sockets --enable-socketpair \
        --enable-headers-api --enable-versioned-symbols \
        --enable-optimize \
        --enable-warnings --enable-libcurl-option \
        --enable-dict --enable-netrc \
        --enable-bearer-auth "${enable_tls_srp}" --enable-dnsshuffle \
        --enable-get-easy-options --enable-progress-meter \
        --with-ca-embed="${CACERT_FILE}" --with-ca-path=/etc/ssl/certs --without-ca-bundle \
        --enable-ares --enable-httpsrr --enable-ipfs "${enable_httpsig}" \
        --disable-ldap --disable-ldaps --enable-ssls-export \
        "${ENABLE_DEBUG}";
}

compile_curl() {
    echo "Compiling curl, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url
    change_dir;

    if [ "${CURL_VERSION}" = "dev" ]; then
        if [ ! -d "curl-dev" ]; then
            git clone --depth 1 https://github.com/curl/curl.git curl-dev;
        fi
        cd curl-dev;
        make clean || true;
    else
        url_from_github curl/curl "${CURL_VERSION}";
        url="${URL}";
        download_and_extract "${url}";
        if [ ! -f src/.checksrc ]; then echo "enable STDERR" > src/.checksrc; fi
        [ -z "${CURL_VERSION}" ] && CURL_VERSION=$(echo "${SOURCE_DIR}" | cut -d'-' -f 2);
    fi

    apply_curl_patches;
    curl_config;

    # Extra objects linked into the curl binary only (not into libcurl), e.g. compile_memmove.
    # They live outside PREFIX so they do not end up in the dev package.
    curl_bin_objs=""
    for obj in "${DIR}/curl-bin-${ARCH}"/*.o; do
        if [ -f "${obj}" ]; then
            curl_bin_objs="${curl_bin_objs} ${obj}"
        fi
    done
    # mimalloc uses 64-bit atomics. armv5, mips, mipsel and powerpc have no instructions for them, so
    # gcc emits __atomic_*_8 calls, which libatomic implements. Unused members are not linked in on
    # the other arches.
    if [ -f "${DIR}/curl-bin-${ARCH}/mimalloc.o" ]; then
        case "$(${CC} -print-file-name=libatomic.a)" in
            /*) curl_bin_objs="${curl_bin_objs} -latomic" ;;
        esac
    fi

    if [ "${ARCH}" = "armv5" ] || [ "${ARCH}" = "armv7l" ] || [ "${ARCH}" = "armv7" ] || [ "${ARCH}" = "mipsel" ] || [ "${ARCH}" = "mips" ] \
        || [ "${ARCH}" = "powerpc" ] || [ "${ARCH}" = "i686" ]; then
        # add -Wno-cast-align to avoid error alignment from 4 to 8
        make -j "$(nproc)" LDFLAGS="-static -all-static -Wl,-s ${LDFLAGS}" CFLAGS="-Wno-cast-align ${CFLAGS}" \
            CURL_LDFLAGS_BIN="${curl_bin_objs}";
    else
        make -j "$(nproc)" LDFLAGS="-static -all-static -Wl,-s ${LDFLAGS}" CURL_LDFLAGS_BIN="${curl_bin_objs}";
    fi

    _copy_license COPYING curl;
    make install;
}

install_curl() {
    mkdir -p "${RELEASE_DIR}/release/bin/"

    ls -l "${PREFIX}/bin/curl";
    _assert_static "${PREFIX}/bin/curl";
    cp -pf "${PREFIX}/bin/curl" "${RELEASE_DIR}/release/bin/curl-linux-${ARCH}${libc_flag}";
    if [ -f "${PREFIX}/bin/trurl" ]; then
        ls -l "${PREFIX}/bin/trurl";
        _assert_static "${PREFIX}/bin/trurl";
        cp -pf "${PREFIX}/bin/trurl" "${RELEASE_DIR}/release/bin/trurl-linux-${ARCH}${libc_flag}";
    fi

    if [ ! -f "${RELEASE_DIR}/release/version.txt" ]; then
        echo "${CURL_VERSION}" > "${RELEASE_DIR}/release/version.txt"
    fi
    if [ ! -f "${RELEASE_DIR}/release/version-info.txt" ]; then
        "${PREFIX}"/bin/curl -V >> "${RELEASE_DIR}/release/version-info.txt" || true
    fi

    if [ -n "${STATIC_LIBRARY}" ]; then
        cp -pf "${CACERT_FILE}" "${PREFIX}/cacert.pem";
        _copy_license "${CACERT_LICENSE_FILE}" ca-bundle;
        XZ_OPT=-9 tar -Jcf "${RELEASE_DIR}/release/curl-linux-${ARCH}-dev-${CURL_VERSION}.tar.xz" -C "${DIR}" "curl-${ARCH}"
    fi
}

_arch_match() {
    local arch_search="$1"
    local arch_array="$2"

    for element in ${arch_array}; do
        if [ "${element}" = "${arch_search}" ]; then
            return 0    # in the array
        fi
    done

    return 1            # not in the array
}

_arch_valid() {
    # Mapping of supported target architectures for different host platforms:
    # - When host is x86_64: supports building for x86_64, aarch64, i686, etc.
    # - When host is aarch64: supports building for x86_64, aarch64, etc.
    local  arch_x86_64="x86_64 aarch64 armv5 armv7 armv7l riscv64 s390x mips64 mips64el powerpc64le mipsel i686 mips powerpc loongarch64"
    local arch_aarch64="x86_64 aarch64 armv5 armv7 armv7l riscv64 s390x mips64 mips64el powerpc64le mipsel i686 mips powerpc loongarch64"

    if [ "${ARCH_HOST}" = "x86_64" ]; then
        result=$(_arch_match "${ARCH}" "${arch_x86_64}")
    elif [ "${ARCH_HOST}" = "aarch64" ]; then
        result=$(_arch_match "${ARCH}" "${arch_aarch64}")
    else
        result=1
    fi

    return ${result}
}

_build_in_docker() {
    echo "Not running in docker, starting a docker container to build cURL."
    local container_image exit_code_file exit_code

    cd "$(dirname "$0")";
    base_name=$(basename "$0")
    current_time=$(date "+%Y%m%d-%H%M")
    container_image=${CONTAINER_IMAGE:-debian:latest}  # or alpine:latest

    container_name="build-curl-${current_time}"
    RELEASE_DIR=${RELEASE_DIR:-/mnt}

    # Run in docker,
    #   delete the container after running,
    #   mount the current directory into the container,
    #   pass all the environment variables to the container,
    #   log the output to a file.
    # A pipeline returns the exit code of tee, save the exit code of docker to a file.
    exit_code_file="${container_name}.exit"
    {
    docker run --rm \
        --name "${container_name}" \
        --network host \
        -v "$(pwd):${RELEASE_DIR}" -w "${RELEASE_DIR}" \
        -e HTTP_PROXY="${HTTP_PROXY}" \
        -e HTTPS_PROXY="${HTTPS_PROXY}" \
        -e RELEASE_DIR="${RELEASE_DIR}" \
        -e TOKEN_READ \
        -e ARCHES="${ARCHES}" \
        -e ENABLE_DEBUG="${ENABLE_DEBUG}" \
        -e CURL_VERSION="${CURL_VERSION}" \
        -e TLS_LIB="${TLS_LIB}" \
        -e OPENSSL_VERSION="${OPENSSL_VERSION}" \
        -e OPENSSL_BRANCH="${OPENSSL_BRANCH}" \
        -e NGTCP2_VERSION="${NGTCP2_VERSION}" \
        -e NGHTTP3_VERSION="${NGHTTP3_VERSION}" \
        -e NGHTTP2_VERSION="${NGHTTP2_VERSION}" \
        -e ZLIB_LIB="${ZLIB_LIB}" \
        -e ZLIB_VERSION="${ZLIB_VERSION}" \
        -e ZLIB_NG_VERSION="${ZLIB_NG_VERSION}" \
        -e ZSTD_VERSION="${ZSTD_VERSION}" \
        -e BROTLI_VERSION="${BROTLI_VERSION}" \
        -e LIBSSH2_VERSION="${LIBSSH2_VERSION}" \
        -e LIBUNISTRING_VERSION="${LIBUNISTRING_VERSION}" \
        -e LIBIDN2_VERSION="${LIBIDN2_VERSION}" \
        -e LIBPSL_VERSION="${LIBPSL_VERSION}" \
        -e ARES_VERSION="${ARES_VERSION}" \
        -e ENABLE_TRURL="${ENABLE_TRURL}" \
        -e TRURL_VERSION="${TRURL_VERSION}" \
        -e LIBC="${LIBC}" \
        -e ENABLE_MIMALLOC="${ENABLE_MIMALLOC}" \
        -e MIMALLOC_VERSION="${MIMALLOC_VERSION}" \
        -e CURL_PATCHES="${CURL_PATCHES}" \
        -e QBT_MUSL_CROSS_MAKE_VERSION="${QBT_MUSL_CROSS_MAKE_VERSION}" \
        -e STATIC_LIBRARY="${STATIC_LIBRARY}" \
        "${container_image}" sh "${RELEASE_DIR}/${base_name}" 2>&1
    echo $? > "${exit_code_file}"
    } | tee -a "${container_name}.log"

    exit_code=$(cat "${exit_code_file}" 2>/dev/null)
    rm -f "${exit_code_file}"

    # Exit script after docker finishes, with the exit code of the container
    exit "${exit_code:-1}";
}

compile() {
    echo "Compiling for ${ARCH}"
    arch_variants;
    build_flags;

    compile_tls;
    if [ "${ZLIB_LIB}" = "zlib-ng" ]; then
        compile_zlib_ng;
    else
        compile_zlib;
    fi
    compile_zstd;
    compile_libunistring;
    compile_libidn2;
    compile_libpsl;
    compile_ares;
    compile_libssh2;
    compile_nghttp3;
    compile_ngtcp2;
    compile_nghttp2;
    compile_brotli;
    compile_mimalloc;
    compile_memmove;
    compile_curl;
    compile_trurl;

    install_curl;
}

main() {
    local base_name current_time container_name arch_temp

    if [ "${ARCHES}" = "" ] && [ "${ARCHS}" = "" ] && [ "${ARCH}" = "" ]; then
        ARCHES="$(uname -m)";
    elif [ "${ARCHES}" = "" ] && [ "${ARCHS}" != "" ]; then
        ARCHES="${ARCHS}";    # previous misspellings, keep this parameter for compatibility
    elif [ "${ARCHES}" = "" ] && [ "${ARCH}" != "" ]; then
        ARCHES="${ARCH}";
    fi

    # If not in docker, run the script in docker and exit
    if [ ! -f /.dockerenv ] && [ ! -f /run/.containerenv ]; then
        _build_in_docker;
    fi

    init_env;                    # Initialize the build env
    install_packages;            # Install dependencies
    set -o errexit -o xtrace;

    prepare_cacert;               # Download & verify curl.se CA bundle once for all arches

    echo "Compiling for all ARCHes: ${ARCHES}"
    for arch_temp in ${ARCHES}; do
        # Set the ARCH env variables
        export ARCH="${arch_temp}"

        if _arch_valid; then
            compile;
        else
            echo "Unsupported architecture ${ARCH} in ${ARCH_HOST}";
        fi
    done
}

# If the first argument is not "--source-only" then run the script,
# otherwise just provide the functions
if [ "$1" != "--source-only" ]; then
    main "$@";
fi
