# Static cURL with latest features for Linux, macOS, and Windows

Static cURL binary built with the latest features, such as ECH, HTTP3, brotli, and zstd.

The script will automatically retrieve the latest version of each component.  
Simply execute it to compile the most recent version.

**Included components**

- [openssl](https://www.openssl.org)
- [libssh2](https://github.com/libssh2/libssh2)
- [nghttp3](https://github.com/ngtcp2/nghttp3)
- [ngtcp2](https://github.com/ngtcp2/ngtcp2)
- [nghttp2](https://github.com/nghttp2/nghttp2)
- [brotli](https://github.com/google/brotli)
- [zstd](https://github.com/facebook/zstd)
- [zlib-ng](https://github.com/zlib-ng/zlib-ng) (default) or [zlib](https://zlib.net)
- [libidn2](https://github.com/libidn/libidn2)
- [c-ares](https://c-ares.haxx.se)
- [libpsl](https://rockdaboot.github.io/libpsl/)
- [trurl](https://curl.se/trurl/)

`curl -V`
- Protocols: dict file ftp ftps gopher gophers http https imap imaps ipfs ipns mqtt mqtts pop3 pop3s rtsp scp sftp smtp smtps telnet tftp ws wss
- Features: alt-svc AsynchDNS brotli CAcert ECH HSTS HTTP2 HTTP3 HTTPS-proxy HTTPSIG HTTPSRR IDN IPv6 Largefile libz proxy-HTTP3 PSL SSL SSLS-EXPORT threadsafe UnixSockets zstd
  - macOS additionally: asyn-rr AppleSecTrust GSS-API Kerberos SPNEGO
  - Windows additionally: asyn-rr Kerberos SPNEGO SSPI Unicode

## Usage

Download the latest release from the [Releases page](https://github.com/stunnel/static-curl/releases/latest).  
Extract the archive and use it.  
The binary is built with GitHub Actions.

### Release files

Starting from cURL 8.20.0, all builds use OpenSSL 4.x with ECH support enabled by default.  
For older releases (before 8.20.0), two versions were provided: one with ECH support and one without.

- `curl-linux-ARCH-musl-VERSION`: binaries for Linux, linked with `musl` (**recommended**)
- `curl-linux-ARCH-glibc-VERSION`: binaries for Linux, linked with `glibc`, see [Known issues](#known-issues) for its limitations
- `curl-linux-ARCH-dev-VERSION`: binaries, headers and static library archives for Linux, linked with `musl`(after curl v8.2.1)
- `curl-macOS-ARCH-VERSION`: binaries for macOS
- `curl-macOS-ARCH-dev-VERSION`: binaries, headers and static library archives for macOS
- `curl-windows-ARCH-VERSION`: binaries for Windows
- `curl-windows-ARCH-dev-VERSION`: binaries, headers and library archives for Windows

A release tagged `VERSION-N` (e.g. `8.23.0-1`) is a rebuild of the same cURL version, e.g. to pick up an updated CA bundle or a security fix in a dependency. It supersedes `VERSION` and any earlier revisions.

## Known issues

### Linux glibc builds

A statically linked glibc still loads shared libraries from the host for some functions: NSS (`getaddrinfo()`, `getpwuid()`, configured in `/etc/nsswitch.conf`) and `iconv` charset conversion (gconv modules). They bring in the host's `libc.so.6`, and when the host's glibc version differs from the one curl was built with, the program can crash (e.g. on Fedora).

Since the releases after 8.24.0 the glibc binaries avoid all of them:

- host names are resolved by c-ares only, which reads `/etc/hosts` and `/etc/resolv.conf` itself. NSS sources such as `myhostname`, `mdns`, `resolve` (systemd-resolved over D-Bus), `sss` or `ldap` are not consulted;
- the home directory is taken from `$CURL_HOME`, `$XDG_CONFIG_HOME` or `$HOME` only, not from the passwd database;
- IDN host names are converted from UTF-8 only: with a non-UTF-8 locale (e.g. `LANG=en_US.ISO-8859-1`) a non-ASCII host name fails with an IDN error.

The `musl` binaries never load host libraries and are recommended. They also resolve names with c-ares only, but read the home directory from `/etc/passwd` when needed. musl supports UTF-8 locales only, so non-UTF-8 IDN input fails there too.

### HTTPS RR lookups and proxies

curl queries the HTTPS resource record (HTTPS RR) of the target host to learn its ALPN (HTTP/3) and ECH settings. This query is sent to the local DNS resolver even when a proxy is used (`-x`, including `socks5h://`), so the name of the target host is visible to the local resolver and the network. With `--doh-url` it goes over DNS-over-HTTPS instead; note that curl connects to the DoH server directly, not through the proxy.  
When the HTTPS RR advertises `h3`, curl may race HTTP/3 against HTTP/2 and use whichever connects first; use `--http2` or `--http3-only` to pin the protocol.

## Compile

This script utilizes `clang`(glibc) and [qbt-musl-cross-make](https://github.com/userdocs/qbt-musl-cross-make)(musl) for cross-compilation on Linux, `mstorsjo/llvm-mingw` for cross-compilation for Windows, providing support for the following architectures:

- Linux
  - x86_64
  - aarch64
  - armv7
  - armv5
  - i686
  - riscv64
  - s390x
  - mips64
  - mips64el
  - mips
  - mipsel
  - powerpc64le
  - powerpc
  - loongarch64
- macOS
  - x86_64
  - aarch64
- Windows
  - x86_64
  - aarch64
  - i686
  - armv7

### How to compile

#### Linux

- Install Docker, clone this Git repository, navigate to the repository directory, and then execute the following command:  
`sh curl-static-cross.sh`  
The script will create a container and compile the host architecture cURL only.  

supported architectures  
- ARCHES: `"x86_64 aarch64 armv7 armv5 riscv64 s390x mips64 mips64el mips mipsel powerpc64le powerpc i686 loongarch64"`

- If you need to specify more parameters, run:  
  ```shell
  docker run --network host --rm -v $(pwd):/mnt -w /mnt \
      --name "build-curl-$(date +%Y%m%d-%H%M)" \
      -e ARCHES="x86_64 aarch64 armv7 armv5 riscv64 s390x mips64 mips64el mips mipsel powerpc64le powerpc i686 loongarch64" \
      -e TLS_LIB="openssl" \
      -e LIBC="glibc" \
      -e QBT_MUSL_CROSS_MAKE_VERSION="" \
      -e CURL_VERSION="" \
      -e OPENSSL_VERSION="" \
      -e NGTCP2_VERSION="" \
      -e NGHTTP3_VERSION="" \
      -e NGHTTP2_VERSION="" \
      -e ZLIB_LIB="zlib-ng" \
      -e ZLIB_VERSION="" \
      -e ZLIB_NG_VERSION="" \
      -e LIBUNISTRING_VERSION="" \
      -e LIBIDN2_VERSION="" \
      -e LIBPSL_VERSION="" \
      -e ARES_VERSION="" \
      -e ENABLE_TRURL="true" \
      -e TRURL_VERSION="" \
      -e ENABLE_MIMALLOC="" \
      -e MIMALLOC_VERSION="" \
      -e CURL_PATCHES="" \
      debian:latest sh curl-static-cross.sh
  ```

#### macOS

Run the following command to compile:

```shell
ARCHES="x86_64 arm64" \
    TLS_LIB=openssl \
    CURL_VERSION="" \
    OPENSSL_VERSION="" \
    NGTCP2_VERSION="" \
    NGHTTP3_VERSION="" \
    NGHTTP2_VERSION="" \
    LIBIDN2_VERSION="" \
    LIBUNISTRING_VERSION="" \
    ZLIB_LIB="zlib-ng" \
    ZLIB_VERSION="" \
    ZLIB_NG_VERSION="" \
    BROTLI_VERSION="" \
    ZSTD_VERSION="" \
    LIBSSH2_VERSION="" \
    LIBPSL_VERSION="" \
    ARES_VERSION="" \
    CURL_PATCHES="" \
    bash curl-static-mac.sh
```

#### Windows

- Install Docker, clone this Git repository, navigate to the repository directory, and then execute the following command:  
  `ARCHES="x86_64 i686 aarch64 armv7" sh curl-static-win.sh`  
  script will create a Linux container and cross-compile cURL via [LLVM MinGW toolchain](https://github.com/mstorsjo/llvm-mingw).

- If you need to specify more parameters, run:
  ```shell
  docker run --network host --rm -v $(pwd):/mnt -w /mnt \
      --name "build-curl-$(date +%Y%m%d-%H%M)" \
      -e ARCHES="x86_64 i686 aarch64 armv7" \
      -e TLS_LIB="openssl" \
      -e CURL_VERSION="" \
      -e OPENSSL_VERSION="" \
      -e NGTCP2_VERSION="" \
      -e NGHTTP3_VERSION="" \
      -e NGHTTP2_VERSION="" \
      -e ZLIB_LIB="zlib-ng" \
      -e ZLIB_VERSION="" \
      -e ZLIB_NG_VERSION="" \
      -e LIBUNISTRING_VERSION="" \
      -e LIBIDN2_VERSION="" \
      -e LIBPSL_VERSION="" \
      -e ARES_VERSION="" \
      -e ENABLE_TRURL="true" \
      -e TRURL_VERSION="" \
      -e CURL_PATCHES="" \
      mstorsjo/llvm-mingw:latest sh curl-static-win.sh
  ```

#### Environment Variables

Supported Environment Variables list:  
For all `VERSION` variables, leaving them blank will automatically fetch the latest version.

- `ARCHES`: The list of architectures to compile. You can set one or multiple architectures from the following options: [Compile](#Compile)
- `TLS_LIB`: The TLS library. Only `openssl` for now.
- `LIBC`: The libc. `glibc`(default) or `musl`, only affects Linux.
- `QBT_MUSL_CROSS_MAKE_VERSION`: The version of qbt-musl-cross-make, only affects `musl`. Check the releases on [qbt-musl-cross-make/releases](https://github.com/userdocs/qbt-musl-cross-make/releases)
- `CURL_VERSION`: The version of cURL. If set to `dev`, will fetch the latest source code of branch `master` from GitHub.
- `OPENSSL_VERSION`: The version of OpenSSL. If set to `dev`, will fetch the branch `OPENSSL_BRANCH` from GitHub.
- `OPENSSL_BRANCH`: The branch that fetch from GitHub, this variable will be ignored if `OPENSSL_VERSION` is not set to `dev`.
- `NGTCP2_VERSION`: The version of ngtcp2.
- `NGHTTP3_VERSION`: The version of nghttp3.
- `NGHTTP2_VERSION`: The version of nghttp2.
- `LIBUNISTRING_VERSION`: The version of libunistring.
- `LIBIDN2_VERSION`: The version of libidn2.
- `LIBSSH2_VERSION`: The version of libssh2.
- `ZLIB_LIB`: The zlib library. `zlib-ng`(default) or `zlib`. `zlib-ng` is built in zlib compatible mode (`ZLIB_COMPAT=ON`) as a drop-in replacement for zlib, with runtime CPU detection for SIMD optimizations.
- `ZLIB_VERSION`: The version of zlib, only affects `ZLIB_LIB=zlib`.
- `ZLIB_NG_VERSION`: The version of zlib-ng, only affects `ZLIB_LIB=zlib-ng`.
- `BROTLI_VERSION`: The version of brotli.
- `ZSTD_VERSION`: The version of zstd.
- `LIBPSL_VERSION`: The version of libpsl.
- `ARES_VERSION`: The version of c-ares.
- `TRURL_VERSION`: The version of trurl.
- `ENABLE_TRURL`: Compile trurl. The default value is `false`, set it to `true` to enable. NOT available for macOS.
- `ENABLE_MIMALLOC`: Link mimalloc into curl as the malloc implementation, only affects Linux `musl`. Enabled by default, set it to `false` to keep musl's malloc.
- `MIMALLOC_VERSION`: The version of mimalloc, only affects Linux `musl`.
- `CURL_PATCHES`: Optional cURL source patches to apply, see [patches](patches/README.md). Fix names separated by spaces, or `all`. Empty by default: the source is built unchanged.
- `ENABLE_DEBUG`: Enable curl debugging. The default value is `false`, set it to `true` to enable. This setting appends `--enable-debug` to the curl compilation options.

The compiled files will be saved in the current `release` directory.

## Important Changes

### zlib-ng by default (cURL release > 8.22.0)

- [zlib-ng](https://github.com/zlib-ng/zlib-ng) replaces zlib by default, providing faster gzip/deflate compression and decompression with SIMD optimizations (SSE/AVX, NEON, etc.) selected at runtime based on the CPU.
- It is built in zlib compatible mode (`ZLIB_COMPAT=ON`), so `curl -V` reports it as `zlib/x.y.z.zlib-ng`, and the `dev` package still provides `libz.a` and `zlib.h`.
- Set `ZLIB_LIB=zlib` to build with the original zlib instead.

Pull Request and performance test result: https://github.com/stunnel/static-curl/pull/180

### Embedded CA certificates (cURL release >= 8.22.0)

- The [curl.se CA bundle](https://curl.se/docs/caextract.html) (`cacert.pem`, checksum-verified at build time) is embedded into every binary via `--with-ca-embed`.
- The binaries no longer depend on a CA file path from the build machine (e.g. Debian's `/etc/ssl/certs/ca-certificates.crt`), so HTTPS works out of the box on any distro, even without a system CA bundle.
- Windows builds no longer ship a separate `curl-ca-bundle.crt` file; they use the same embedded bundle.
- `cacert.pem` is included in each `dev` package, and its SHA256 is recorded in the release notes.
- You can still override the trust store at runtime with `--cacert` / `--capath` or the `CURL_CA_BUNDLE` / `SSL_CERT_FILE` / `SSL_CERT_DIR` environment variables.
- Linux builds after 8.24.0 also trust the OpenSSL hashed certificate directory `/etc/ssl/certs` on top of the embedded bundle when it exists, so CAs installed on the system (e.g. with `update-ca-certificates`) are accepted too. Before, only the x86_64 glibc build did this.

### Linux build changes (releases after 8.24.0)

- **c-ares only DNS**: `--enable-threaded-resolver` is no longer used on Linux, c-ares resolves A/AAAA and HTTPS RR. The `asyn-rr` feature is gone from `curl -V` on Linux. See [Known issues](#linux-glibc-builds).
- **musl performance**:
  - on non-x86 arches a memmove() that copies overlapping buffers in chunks is linked into curl. musl's C memmove() copied byte by byte in the case OpenSSL hits on every TLS record, which doubled the CPU time of HTTPS downloads on aarch64;
  - [mimalloc](https://github.com/microsoft/mimalloc) replaces musl's malloc in the curl binary (set `ENABLE_MIMALLOC=false` to disable), avoiding hundreds of mmap/munmap calls per request.
- **Hardening**: `-fstack-protector-strong` everywhere, `-fcf-protection=full` on x86, `-mbranch-protection=standard` (PAC/BTI) on aarch64, and `-D_FORTIFY_SOURCE=3` for glibc. The musl binaries are static PIE on every arch, the glibc binaries where the toolchain supports it (x86_64, aarch64, i686, riscv64, s390x, loongarch64; the others stay non-PIE static). Relative relocations are packed with DT_RELR where the linker supports it (x86_64, aarch64, i686, loongarch64, and powerpc64le musl). BTI is only enforced in the aarch64 glibc binary, because musl's own objects carry no BTI marking; PAC works in both.

### ECH enabled by default (cURL release >= 8.20.0)

- All builds now use OpenSSL 4.x with ECH (Encrypted Client Hello) enabled by default, so there is only one build variant per platform.
- The `ENABLE_ECH` variable has been removed.
- For older releases (cURL < 8.20.0), two variants were provided (with and without ECH). OpenSSL 3.x can still be selected via `OPENSSL_VERSION` for compatibility.

### Platform-specific features

- **Windows**: built with `--enable-sspi` and `--enable-windows-unicode` (SSPI authentication and Unicode file names/arguments).
  - Certificates are verified against the embedded CA bundle by default, or against a `curl-ca-bundle.crt` placed next to `curl.exe` (releases after 8.24.0 no longer search the current directory and `PATH`). Pass `--ca-native` (or put `ca-native` in `_curlrc`) to also trust the Windows certificate store (ROOT and CA), e.g. for corporate or locally installed root CAs.
- **macOS**: built with `--with-apple-sectrust` and `--enable-ca-native` (cURL release > 8.22.0), so certificates can be verified via the Apple Security framework / system keychain. This is not the default: the curl tool always loads the embedded CA bundle, and libcurl only uses the native store by itself when no CA bundle is set. Pass `--ca-native` (or put `ca-native` in `~/.curlrc`) to also trust the keychain: certificates the embedded bundle cannot verify are then checked with SecTrust, e.g. for corporate or locally installed root CAs.

### Other changes

- **No more `Insufficient randomness` errors**: OpenSSL is now built with a private `openssldir` (`/opt/static-curl/ssl`) instead of `/etc/ssl`, so it no longer loads the host's `/etc/ssl/openssl.cnf`, which could break random seeding on some distros.
- **SMB and NTLM** are explicitly enabled again, as they are disabled by default since cURL 8.20.0. SMB support was [removed](https://github.com/curl/curl/pull/22652) in cURL 8.23.0, so `smb`/`smbs` are only available for cURL < 8.23.0. NTLM support was [removed](https://github.com/curl/curl/pull/22933) in cURL 8.24.0, so it is only available for cURL < 8.24.0.
- **TLS-SRP** was [removed](https://github.com/curl/curl/blob/master/docs/DEPRECATE.md) in cURL 8.22.0, so it is only enabled for cURL < 8.22.0.
- **HTTP Message Signatures** ([RFC 9421](https://www.rfc-editor.org/rfc/rfc9421)) are enabled (`--enable-httpsig`, experimental) for cURL >= 8.22.0, requests can be signed with `--httpsig-key`, `--httpsig-keyid`, `--httpsig-algo` (`ed25519` or `hmac-sha256`) and `--httpsig-headers`.
- **`--libcurl` option** is enabled (`--enable-libcurl-option`), so `curl --libcurl file.c` can generate libcurl source code.
- **Podman** can be used as a drop-in replacement for Docker when building for Linux and Windows.
