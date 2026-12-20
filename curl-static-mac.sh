#!/usr/bin/env bash

# To compile locally, clone the Git repository, navigate to the repository directory,
# and then execute the following command:
# ARCHES="x86_64 arm64" CURL_VERSION=8.19.0 TLS_LIB=openssl OPENSSL_VERSION=4.0.0 bash curl-static-mac.sh


shopt -s expand_aliases;
alias grep=rg;
alias sed=gsed;
alias awk=gawk;
alias stat=gstat;
alias make=gmake;

init_env() {
    local number
    export DIR="${DIR:-${HOME}/build}"
    export RELEASE_DIR=${RELEASE_DIR:-${HOME}};
    number=$(sysctl -n hw.ncpu 2>/dev/null)
    export CPU_CORES=${number:-1}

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

    mkdir -p "${DIR}"
}

install_packages() {
    # xcode-select --install 2>&1 || sudo xcodebuild -license accept; sudo xcode-select --install
    brew install --quiet automake autoconf libtool binutils pkg-config coreutils make \
         curl wget git jq xz ripgrep gnu-sed gawk groff gnupg pcre2 cunit ca-certificates;
}

_clang_path() {
    # find the path of clang
    clang_path=$(which clang || true)
    clang_pp_path=$(which clang++ || true)

    if [ -z "${clang_path}" ] || [ -z "${clang_pp_path}" ]; then
        echo "clang not found"
        exit 1
    fi
}

arch_variants() {
    echo "Setting up the ARCH and OpenSSL arch"
    export LDFLAGS="-framework CoreFoundation -framework SystemConfiguration"
    # Build every dependency with -O3 like the Linux and Windows builds, instead of each project's
    # default (-g -O2 for the autotools ones). Reset per arch, so flags added by curl_config for
    # one arch do not leak into the next.
    export CFLAGS="-O3"
    export PREFIX="${DIR}/curl-${ARCH}"
    export PKG_CONFIG_PATH="${PREFIX}/lib/pkgconfig:${PREFIX}/lib64/pkgconfig"
    export PKG_CONFIG="pkg-config --static"

    echo "Architecture: ${ARCH}"
    echo "Prefix directory: ${PREFIX}"

    _clang_path;
    [ -z "${ARCH}" ] && ARCH="$(uname -m)"
    case "${ARCH}" in
        x86_64)   ARCHFLAGS="-arch x86_64"
                  OPENSSL_ARCH="darwin64-x86_64-cc"
                  TARGET="x86_64-apple-darwin"
                  export CC="${clang_path} -target x86_64-apple-macos11"
                  export CXX="${clang_pp_path} -target x86_64-apple-macos11"
                  ;;
        arm64)    ARCHFLAGS="-arch arm64"
                  OPENSSL_ARCH="darwin64-arm64-cc"
                  TARGET="aarch64-apple-darwin"
                  export CC="${clang_path} -target arm64-apple-macos11"
                  export CXX="${clang_pp_path} -target arm64-apple-macos11"
                  ;;
    esac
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

        FILENAME=$(curl --retry 5 --retry-max-time 120 -sIL "${url}" | sed -n -e 's/^Content-Disposition:.*filename=//ip' | \
            tail -1 | sed 's/\r//g; s/\n//g; s/\"//g' | grep -oP '[\x20-\x7E]+' || true)
        if [ "${FILENAME}" = "" ]; then
            FILENAME=${url##*/}
        fi

        echo "Downloaded ${FILENAME}"
    else
        echo "Already downloaded ${FILENAME}"
    fi

    # If the file is a tarball, extract it
    if echo "${FILENAME}" | grep -qP '.*\.(tar\.xz|tar\.gz|tar\.bz2|tgz)$'; then
        # SOURCE_DIR=$(echo "${FILENAME}" | sed -E "s/\.tar\.(xz|bz2|gz)//g" | sed 's/\.tgz//g')
        SOURCE_DIR=$(tar -tf "${FILENAME}" | head -n 1 | cut -d'/' -f1)
        [ -d "${SOURCE_DIR}" ] && rm -rf "${SOURCE_DIR}"
        tar -xf "${FILENAME}"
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
            shasum -a 256 -c cacert.pem.sha256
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

    ./configure --prefix="${PREFIX}" --static;
    make -j "${CPU_CORES}";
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
    # SIMD code paths are selected at runtime.
    cmake -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="${PREFIX}" -DCMAKE_INSTALL_LIBDIR=lib \
        -DCMAKE_OSX_ARCHITECTURES:STRING="${ARCH}" \
        -DBUILD_SHARED_LIBS=OFF -DZLIB_COMPAT=ON -DBUILD_TESTING=OFF \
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

    ./configure --host="${TARGET}" --prefix="${PREFIX}" --disable-rpath --disable-shared;
    make -j "${CPU_CORES}";
    make install;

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

    ./configure \
        --host="${TARGET}" \
        --with-libunistring-prefix="${PREFIX}" \
        --prefix="${PREFIX}" \
        --disable-shared;
    make -j "${CPU_CORES}";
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

    LDFLAGS="-L${PREFIX}/lib -L${PREFIX}/lib64 ${LDFLAGS}" \
      ./configure --host="${TARGET}" --prefix="${PREFIX}" \
        --enable-static --enable-shared=no --enable-builtin --disable-runtime;
    make -j "${CPU_CORES}";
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
    local url ssl3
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

    # ssl3 is deprecated in 4.x
    major_ver="${OPENSSL_VERSION%%.*}"
    if [ "${OPENSSL_VERSION}" = "dev" ] || { [ "${major_ver}" -ge 4 ] 2>/dev/null; }; then
        ssl3=""
    else
        ssl3="enable-ssl3 enable-ssl3-method"
    fi

    ./Configure \
        ${OPENSSL_ARCH} \
        -fPIC \
        --prefix="${PREFIX}" \
        --openssldir=/opt/static-curl/ssl \
        threads no-shared \
        enable-ktls \
        enable-ec_nistp_64_gcc_128 \
        enable-tls1_3 \
        ${ssl3} \
        enable-des enable-rc4 \
        enable-weak-ssl-ciphers;

    make -j "${CPU_CORES}";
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

    LDFLAGS="-L${PREFIX}/lib ${LDFLAGS}" CFLAGS="-O3" \
        ./configure --host="${TARGET}" --prefix="${PREFIX}" --enable-static --enable-shared=no \
            --with-crypto=openssl --with-libssl-prefix="${PREFIX}";
    make -j "${CPU_CORES}";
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
    make -j "${CPU_CORES}";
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

    make -j "${CPU_CORES}";
    make install;

    [[ ! -f "${PREFIX}/include/ngtcp2/ngtcp2_crypto.h" ]] && cp -a crypto/includes/ngtcp2/ngtcp2_crypto.h "${PREFIX}/include/ngtcp2/"
    [[ ! -f "${PREFIX}/include/ngtcp2/ngtcp2_crypto_openssl.h" ]] && cp -a crypto/includes/ngtcp2/ngtcp2_crypto_quictls.h "${PREFIX}/include/ngtcp2/"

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
    ./configure --host="${TARGET}" --prefix="${PREFIX}" --enable-static --enable-shared=no \
        --enable-lib-only --disable-dependency-tracking;
    make -j "${CPU_CORES}";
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

    mkdir -p out
    cd out/

    PKG_CONFIG="pkg-config --static" \
        cmake -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="${PREFIX}" -DBUILD_SHARED_LIBS=OFF \
        -DCMAKE_OSX_ARCHITECTURES:STRING="${ARCH}" ..;
    PKG_CONFIG="pkg-config --static" \
        cmake --build . --config Release --target install;

    _copy_license ../LICENSE brotli;
    cd "${PREFIX}/lib/"
    if [ -f libbrotlidec-static.a ] && [ ! -f libbrotlidec.a ]; then ln -f libbrotlidec-static.a libbrotlidec.a; fi
    if [ -f libbrotlienc-static.a ] && [ ! -f libbrotlienc.a ]; then ln -f libbrotlienc-static.a libbrotlienc.a; fi
    if [ -f libbrotlicommon-static.a ] && [ ! -f libbrotlicommon.a ]; then ln -f libbrotlicommon-static.a libbrotlicommon.a; fi
}

compile_zstd() {
    echo "Compiling zstd, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url
    change_dir;

    url_from_github facebook/zstd "${ZSTD_VERSION}"
    url="${URL}"
    download_and_extract "${url}"

    PKG_CONFIG="pkg-config --static" \
        make -j "${CPU_CORES}" PREFIX="${PREFIX}";
    make install;

    _copy_license LICENSE zstd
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
    local with_ech enable_gssapi_apple enable_smb enable_ntlm enable_proxy_http3 enable_tls_srp enable_httpsig

    # Resolve OpenSSL 4.x compatibility issues where API returns 'const' pointers.
    # These flags prevent "discarded-qualifiers" warnings from being treated as errors 
    # when -Werror is enabled.
    # - GCC: -Wno-error=discarded-qualifiers
    # - Clang: -Wno-error=incompatible-pointer-types-discards-qualifiers
    major_ver="${OPENSSL_VERSION%%.*}"
    if [ "${OPENSSL_VERSION}" = "dev" ] || { [ "${major_ver}" -ge 4 ] 2>/dev/null; }; then
        echo "OpenSSL 4.x detected, enabling ECH support"
        with_ech="--enable-ech"
        export CFLAGS="${CFLAGS} \
            -Wno-error=incompatible-pointer-types-discards-qualifiers \
            -Wno-error=cast-qual"
    fi

    # if curl version >= 8.22.0, enable GSSAPI on Apple platforms
    if _curl_version_ge 8.22.0; then
        echo "cURL version ${CURL_VERSION} supports GSSAPI on Apple platforms, enabling it"
        enable_gssapi_apple="--enable-gssapi-apple"
    fi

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

    ./configure \
        --host="${ARCH}-apple-darwin" \
        --prefix="${PREFIX}" \
        --disable-shared --enable-static \
        --with-openssl --with-brotli --with-zstd \
        --with-nghttp2 --with-nghttp3 --with-ngtcp2 \
        --with-libidn2 --with-libssh2 \
        "${with_ech}" \
        "${enable_gssapi_apple}" \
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
        --enable-threaded-resolver --enable-optimize \
        --enable-warnings --enable-libcurl-option \
        --enable-dict --enable-netrc \
        --enable-bearer-auth "${enable_tls_srp}" --enable-dnsshuffle \
        --enable-get-easy-options --enable-progress-meter \
        --with-apple-sectrust --enable-ca-native \
        --with-ca-embed="${CACERT_FILE}" \
        --enable-ares --enable-httpsrr --enable-ipfs "${enable_httpsig}" \
        --disable-ldap --disable-ldaps --disable-rtsp \
        --disable-rtmp --disable-rtmps --enable-ssls-export \
        "${ENABLE_DEBUG}" \
        CFLAGS="-I${PREFIX}/include" \
        CPPFLAGS="-I${PREFIX}/include";
}

compile_curl() {
    echo "Compiling cURL, Arch: ${ARCH}" | tee "${RELEASE_DIR}/running"
    local url
    change_dir;

    # move the dylib
    mkdir -p "${PREFIX}/lib/dylib"
    mv "${PREFIX}/lib/"*.dylib "${PREFIX}/lib/dylib/"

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
        [ -z "${CURL_VERSION}" ] && CURL_VERSION=$(echo "${SOURCE_DIR}" | cut -d'-' -f 2);
    fi

    if [ ! -f src/.checksrc ]; then echo "enable STDERR" > src/.checksrc; fi
    apply_curl_patches;
    curl_config;
    LDFLAGS="-L${PREFIX}/lib -static -all-static -Wl,-s ${LDFLAGS}" \
        CFLAGS="-I${PREFIX}/include -I${PREFIX}/include/brotli" \
        CPPFLAGS="-I${PREFIX}/include -I${PREFIX}/include/brotli" \
        make -j "${CPU_CORES}";

    _copy_license COPYING curl;
    make install;
}

install_curl() {
    mkdir -p "${RELEASE_DIR}/release/bin/"

    ls -l "${PREFIX}"/bin/curl;
    cp -pf "${PREFIX}/bin/curl" "${RELEASE_DIR}/release/bin/curl-macos-${ARCH}";

    ${PREFIX}/bin/curl -V || true

    if [ ! -f "${RELEASE_DIR}/version.txt" ]; then
        echo "${CURL_VERSION}" > "${RELEASE_DIR}/version.txt"
    fi

    cp -pf "${CACERT_FILE}" "${PREFIX}/cacert.pem";
    _copy_license "${CACERT_LICENSE_FILE}" ca-bundle;
    XZ_OPT=-9 tar -Jcf "${RELEASE_DIR}/release/curl-macos-${ARCH}-dev-${CURL_VERSION}.tar.xz" -C "${DIR}" "curl-${ARCH}"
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
    local arches="x86_64 arm64"
    return $(_arch_match "${ARCH}" "${arches}")
}

compile() {
    arch_variants;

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
    compile_curl;

    install_curl;
}

main() {
    local arch_temp

    if [ "${ARCHES}" = "" ] && [ "${ARCHS}" = "" ] && [ "${ARCH}" = "" ]; then
        ARCHES="$(uname -m)";
    elif [ "${ARCHES}" = "" ] && [ "${ARCHS}" != "" ]; then
        ARCHES="${ARCHS}";    # previous misspellings, keep this parameter for compatibility
    elif [ "${ARCHES}" = "" ] && [ "${ARCH}" != "" ]; then
        ARCHES="${ARCH}";
    fi

    init_env;                    # Initialize the build env
    install_packages;            # Install dependencies
    set -o errexit -o xtrace;

    prepare_cacert;               # Download & verify curl.se CA bundle once for all arches

    echo "Compiling for all ARCHes: ${ARCHES}"
    for arch_temp in ${ARCHES}; do
        # Set the ARCH env variables
        export ARCH=${arch_temp}

        if _arch_valid; then
            compile;
        else
            echo "Unsupported architecture ${ARCH}";
        fi
    done
}

# If the first argument is not "--source-only" then run the script,
# otherwise just provide the functions
if [ "$1" != "--source-only" ]; then
    main "$@";
fi
