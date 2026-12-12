# Local discovery

How the client finds GLKVM devices on a LAN, and what the evidence for each
mechanism is.

## What the vendor does

The desktop apps do **not** discover locally. Their device list comes from the GL
cloud (`GET /deviceList` against `m-kvm-api.astrowarp.net`), and the renderer's
"no device found" help link points at a cloud-account FAQ. There is no mDNS
dependency in `resources/app.asar` (`package.json` lists only
`@electron-toolkit/*` and `electron-store`).

The device firmware is more interesting:

| Evidence | Meaning |
|---|---|
| `rootfs/etc/init.d/S79mdnsd` starts `/usr/sbin/mdnsd` | Apple's Bonjour responder runs on the device |
| `rootfs/usr/sbin/mdnsd`, `rootfs/usr/bin/dns-sd` | Full mDNS responder plus client tools |
| `rootfs/etc/hostname` = `glkvm` | Default mDNS hostname is `glkvm.local` |
| `rootfs/etc/kvmd/janus/janus.jcfg` `ignore_mdns = true` | Janus is configured not to advertise itself |
| `GET /api/info`, `GET /api/upgrade/version` unauthenticated | A probe can identify a device without credentials |

So: the device answers for `glkvm.local` and may register HTTP services, but
nothing in the firmware guarantees a vendor-specific service type. Discovery
therefore cannot rely on a single announcement.

## What the client does

`packages/kvm_core/lib/src/discovery` implements two independent paths, both
confirmed through the same probe:

1. **mDNS browse** (`MdnsBrowser`): queries `_https._tcp.local`,
   `_http._tcp.local`, `_glkvm._tcp.local` and `_pikvm._tcp.local`, resolves SRV
   targets to IPv4 addresses, and also resolves the hostnames `glkvm.local` and
   `pikvm.local` directly. Timeboxed to four seconds; failure to start multicast
   yields an empty list rather than an error.
2. **Subnet scan** (`DeviceScanner`): enumerates local IPv4 interfaces, treats
   each as a `/24` (dart:io does not expose netmasks), and probes port 443 with
   bounded concurrency (32 workers, 4096-host cap). Progress is reported
   monotonically so the UI can show "scanned N of M".

Every candidate is confirmed by `KvmdProbe`:

- `GET /api/info?fields=meta` must return `{"ok":true,"result":{"meta":...}}`
  with `meta.server` or `meta.host`. Anything else is rejected, so a router or a
  NAS on port 443 is not reported as a device.
- `GET /api/upgrade/version` is fetched best-effort for model and firmware; a 404
  does not disqualify the device.
- Self-signed certificates are accepted for the probe (same trust decision as the
  session).

Results from both paths are merged by host, preferring the richer record, and
sorted by model and address.

## Limits

- A `/24` scan takes roughly 14 seconds on a quiet LAN with 254 addresses and a
  2-second timeout per host; devices on other subnets are only found via mDNS.
- Multicast is often filtered on guest or enterprise Wi-Fi; the scan path exists
  for exactly that case.
- Devices with a custom hostname are found by the scan, not by the `glkvm.local`
  lookup.
- The probe only speaks HTTPS on 443. A device published behind a port forward
  must be entered manually.

## Verifying

```bash
cd apps/glkvm
dart run tool/fake_device.dart --port 8090
dart run tool/discover.dart --http --port 8090 --subnet 127.0.0.1/32 --no-mdns
# found: GLKVM RM1 · 127.0.0.1 · 1.10.3 at http://127.0.0.1:8090 (scan)
```

Unit tests (`packages/kvm_core/test/discovery_test.dart`) cover subnet parsing,
probe accept/reject shapes, scanner progress and caps, deduplication, and the
mDNS path's failure tolerance.
