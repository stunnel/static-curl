# Patches

Patches that the build scripts apply to the upstream sources before compiling.

## Layout

```
patches/<component>/<fix-name>/<variant>.patch
```

- `<component>`: the source the patches belong to, only `curl` for now.
- `<fix-name>`: one directory per fix.
- `<variant>.patch`: the same fix for different upstream versions, e.g. `curl-8.23.0.patch` and `curl-8.24.0.patch`.
  They are `patch -p1` format, relative to the root of the source tree.

## How they are applied

`apply_patches <component>` runs in the extracted source tree, after the download and before `configure`:

- For every fix, the variants are tried in file name order and the first one that applies cleanly is used.
- A fix that is already applied is skipped.
- If no variant of a fix applies, the build **fails**, so a release never silently ships without a fix.
  Add a variant for the new upstream version, or delete the fix directory once upstream has fixed it.
- With `CURL_VERSION=dev` a fix that does not apply only prints a warning.

## Current patches

| Fix | Versions | Description |
|-----|----------|-------------|
| `curl/httpsrr-proxy-dns-leak` | 8.23.0, >= 8.24.0 | Do not send a local HTTPS-RR DNS query for the destination host when the proxy resolves it (`socks5h://`, `socks4a://`, HTTP `CONNECT` tunnel). [#191](https://github.com/stunnel/static-curl/issues/191) |
