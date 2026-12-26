# v2rayN TUN startup fix

This document describes the current 7.25.6.alex implementation. See the [custom-feature map](CUSTOM_FEATURES.md) for source files, checks and format-compatibility limits.

## Problem

On some Windows systems, v2rayN TUN mode may fail to start after Windows logon or on the first application launch. TUN may begin working only after restarting v2rayN.

Typical symptoms:

- TUN mode is enabled in settings but the TUN interface is not created;
- the first launch does not route traffic through TUN;
- restarting v2rayN makes TUN work;
- the proxy core exits during TUN initialization;
- startup succeeds only after Windows networking and related services have finished initializing.

## Delayed TUN activation

The Windows WPF application includes a delayed TUN startup option:

```text
-tundelay <seconds>
```

Examples:

```text
v2rayN.exe -tundelay 10
v2rayN.exe -tundelay 20
v2rayN.exe -tundelay 0
v2rayN.exe -tundelay=30
```

Behavior:

- the presence of `-tundelay` suppresses TUN during initial application startup;
- a positive value enables TUN after the specified delay;
- `-tundelay 0` leaves TUN disabled until it is enabled manually;
- an invalid or missing value is logged and also leaves TUN disabled;
- the delay allows the proxy core and Windows network environment to initialize before TUN activation.

## TUN startup retry and fallback

On Windows, when TUN is enabled with Xray or sing-box, the custom startup logic observes the process responsible for TUN. This can be the main core or a separate TUN pre-core used with a custom profile.

- The default observation period is 20 seconds.
- If no process is created or the core exits during the observation period, startup is retried.
- A maximum of three attempts is made.
- The pause between attempts is five seconds.
- If TUN is disabled manually during observation or the retry delay, the pending sequence is cancelled.
- If all attempts fail, TUN is disabled and the selected server is started without TUN as a fallback.

The observation period is configured in `finetunes.ini` next to the application:

```ini
TunStartObservationSeconds=20
```

Accepted values are 20–300 seconds. Missing or invalid values are replaced with the default value of 20 seconds; the file is created or updated when writable. The setting is read when CoreManager is created, so restart the application after changing it.

A successful observation means that the watched process stayed running for the configured period. It does not check the TUN interface, routes or end-to-end connectivity. The startup path no longer removes Wintun devices with `pnputil /remove-device` before launching the core.

## Custom Xray/HAPP JSON profiles

When importing a full Xray JSON configuration, the application detects the first SOCKS inbound with a valid port (1–65535) and retains it as the pre-SOCKS port. Array imports perform the same detection for each configuration. An explicitly supplied import port takes precedence; otherwise the detected port is preserved.

For a custom profile that uses a separate TUN pre-core, startup proceeds in this order:

1. Start the main core with the custom configuration.
2. Wait for the proxy port used by the pre-core, for up to five seconds.
3. Start and observe the TUN pre-core, with up to three attempts and five-second pauses.
4. If startup fails, stop the processes, disable TUN, save the setting and restart the selected profile without TUN.

Disabling TUN during observation or a retry delay cancels the pending sequence. The processes are stopped so the queued reload without TUN can continue.

Full Custom JSON is saved and copied to the core without automatic conversion from legacy `settings.vnext` to flat `settings`. SOCKS-port detection and VLESS-link extraction do not guarantee that an old complete JSON configuration is compatible with a new Xray core. XKeen's `new_format` affects only its own export.

## Core reload queue and process shutdown

Reload requests carry a sequence number, source, selected profile ID and TUN state. While a reload is active, only the latest pending request is kept. Before execution, a request is discarded if its profile or TUN state no longer matches the current selection. This applies to startup, manual reloads, profile changes, settings changes and subscription/update notifications.

When stopping a core, the application sends a termination request and waits for process exit for up to five seconds. If that wait times out and the process is still running, it attempts termination again and logs the result; startup can continue even if the old process has not exited.

## Diagnostics

Check the v2rayN log for messages related to:

- application startup and the parsed `-tundelay` value;
- delayed TUN activation;
- reload request numbers and sources, queued/replaced requests and `discarded as stale` messages;
- core load numbers, main/pre-core types and process IDs;
- proxy-core start and stop operations, stop duration, exit codes and termination timeouts;
- TUN attempt numbers and observation results;
- retry delays and cancellation;
- fallback startup without TUN;
- TUN initialization or process-exit errors;
- subscription request headers.

The Xray message `Unables to find local process name: common/net: not found` concerns lookup of the owner of a particular connection, before comparison with configured process names. An application listed in a rule does not have to be running; its absence alone does not produce this message. Routing can continue through other rules. See the [runtime audit](../reports/RUNTIME_AUDIT_2026-12-26.md) for the checked configuration and limits of the diagnosis.

## HWID and custom subscription headers

The application reads the subscription HWID and other HTTP headers from `hwid` next to the executable, falling back to `agent_v` only when `hwid` is absent. An `x_hwid` or `x-hwid` entry is sent as the `x-hwid` HTTP header. This supports subscription services that require a device identifier or client headers.

Supported keys include:

```ini
user_agent=Throne/1.1.6
x_hwid=00000000-0000-0000-0000-000000000000
x_device_os=Windows
x_ver_os=10.0.17763
x_device_model=VirtualBox
```

Both files accept UTF-8 text with `key=value` or whitespace-separated `key value` entries, blank lines, and comments beginning with `;` or `#`. Header names may use underscores or hyphens; the last duplicate key wins without case sensitivity. A custom User-Agent is passed unchanged to both HTTP download paths.

The `V2RAYN_AGENT_V_PATH` environment variable can select a different file or directory. If it specifies a directory, the same `hwid`-first priority applies. Relative paths are resolved from the application directory, and environment variables in the configured path are expanded.

The SUBSCRIPTION REQUEST block logs the server origin without the URL path, user information or query string, the selected User-Agent and file headers. It is not a complete dump of the per-subscription RequestHeaders. Authorization, cookie, API-key, token and secret headers recognized by the logger are masked; x-hwid and device headers are visible. Other log messages, including failed subscription imports, can contain private data. See [the README](../../../README.md) for the header mapping and examples, and [the feature map](CUSTOM_FEATURES.md) for header precedence and file-selection limits.

## Scope and status

These changes are intended to improve recovery from specific TUN startup failures. They do not guarantee a fix for every Windows networking, Wintun, Xray, sing-box, driver, security-software, or configuration problem.

This behavior is implemented in the current custom source tree. Check the version of a downloaded package separately. These project-specific startup changes are not presented as an official upstream v2rayN feature.
