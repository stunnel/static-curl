# Optional patches

Source patches that the build scripts can apply to cURL. **None of them is applied by default**, and the released binaries are built from the unmodified upstream source.

To apply patches, set `CURL_PATCHES` to the fix names (directories under `patches/curl`) separated by spaces, or to `all`. In GitHub Actions, it is an input of the manually run `build-and-release` workflow.

```shell
CURL_PATCHES="httpsrr-proxy-dns-leak" ARCHES="x86_64" sh curl-static-win.sh
```

## Layout

```
patches/curl/<fix-name>/curl-<version>.patch
```

The `*.patch` files of a fix are variants of the same change for different cURL versions, in `patch -p1` format. They are tried in file name order, and the first one that applies is used. If a requested fix does not exist, or none of its variants applies, the build fails.

## Patches

| Fix | cURL | Description |
|-----|------|-------------|
| `httpsrr-proxy-dns-leak` | 8.23.0, 8.24.0 | Do not send a local HTTPS-RR DNS query for the destination when the proxy resolves it (`socks5h://`, `socks4a://`, HTTP `CONNECT` tunnel). The query is still sent with `--doh-url`, so ECH through such a proxy needs DoH. [#191](https://github.com/stunnel/static-curl/issues/191) |
