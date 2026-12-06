# Security and privacy

## Data handling

The monitoring code reads local operating system data. MacMonitor sends no telemetry and opens no network sockets. Network interface addresses are formatted numerically for the details panel, which avoids DNS lookups. Recent trend samples are kept in memory. Settings use the app's `UserDefaults` domain.

The app uses App Sandbox and Hardened Runtime. Its explicit entitlement enables App Sandbox. The app's optional launch-at-login setting registers the main app through `SMAppService`.

## Build verification

The build script supports local ad hoc signing and accepts `MACMONITOR_SIGN_IDENTITY` for a signing identity installed on the build Mac. The command-line performance sampler is a development tool kept outside the application bundle.

```sh
codesign --verify --strict --verbose=2 build.nosync/MacMonitor.app
codesign -d --entitlements - build.nosync/MacMonitor.app
otool -L build.nosync/MacMonitor.app/Contents/MacOS/MacMonitor
```

See the [verification report](TEST_REPORT.md) for the checks run on the current source.
