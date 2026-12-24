# FileFerry for Huginn

Turn a signed Huginn file pointer, UTF-8 text or Base64 data into an expiring [FileFerry](https://fileferry.tinysmartapps.com/) download link. A second agent reports the storage and download credits available to the connected account.

## Install

Use a Huginn installation with Ruby 3.4 or later and `huginn_agent` 0.6.4 or later in the 0.6 series. File mode requires a Huginn build with signed file pointers. For older installations, use text or Base64 mode.

For installation from RubyGems, add the following to Huginn's `.env` once version 1.0.0 is available:

```dotenv
ADDITIONAL_GEMS=huginn_fileferry_agent(= 1.0.0)
```

To install from [the GitHub source](https://github.com/mikando/huginn_fileferry_agent/tree/v1.0.0), check out tag `v1.0.0`. For a local checkout, make the gem directory accessible to the web process and every worker. Add this entry to Huginn's `.env`, using the absolute path **inside** the runtime:

```dotenv
ADDITIONAL_GEMS=huginn_fileferry_agent(path: /opt/huginn_fileferry_agent)
```

Append the entry with a comma if you already use other gems. Run `bundle install` in the Huginn directory and restart the web and worker processes. For Docker, mount the checkout read-only at that path and provide the setting to all Huginn services. The official image installs its bundle during startup. See the [Huginn agent documentation](https://github.com/huginn/huginn_agent).

To use a built gem instead, put `huginn_fileferry_agent-1.0.0.gem` in the Huginn application's `vendor/cache/` directory. Set the additional gem entry to `huginn_fileferry_agent(= 1.0.0)` and run `bundle install --local` with the other dependencies already installed.

## Connect your account

1. In a FileFerry client, open **Settings → Upload token → Copy upload token**.
2. In Huginn, open **Credentials**. Create a text credential named `fileferry_upload_token` and paste the token into its value.
3. Use this credential **name** in both agents. To monitor another account, create a separate credential and change `upload_credential`.

Use the same account in a FileFerry client to review previous shares and manage credits. Keep tokens and passwords out of event payloads and exported scenarios. Limit access to events containing a file or download link.

## Try the example

Import [credit-report.json](examples/credit-report.json) from **Scenarios → Import Scenario**. Leave the schedule on **Never** and select **Run** on **Check credits**.

```text
Check credits  →  Share a one-day CSV  →  Prepare message
```

The first agent reads the balance. The second puts both values in `fileferry-credits.csv` and shares it for one day. The final Event Formatting Agent emits a subject and message containing the link. No email is sent. Open its latest event after the workers propagate the events.

Each run of this scenario creates a share and uses credits. To check the balance without uploading, run an unconnected Get Credits agent.

## FileFerry Share File Agent

Connect an event source. Each incoming event creates one share.

| Option | Purpose |
| --- | --- |
| `mode` | `file` (default) reads a signed file pointer from a source agent owned by the same user. `text` and `base64` read the rendered content field. |
| `content` | Liquid template for text or standard Base64, default `{{ content }}`. Use the encoded bytes without a data URI prefix. A URL supplied as text is shared as text. |
| `file_name` | Name with extension. Required for text and Base64. File mode uses the source basename when empty. |
| `keep_for_days` | Whole number from 1 to 365. Defaults to 1. |
| `password_credential` | Optional name of a separate text credential for the download password. A missing named credential stops the upload. |
| `logo_url` | Optional HTTPS logo URL. |
| `direct_download` | Defaults to `false` for the FileFerry download page. Set to `true` to request a direct download. |

For large files prefer a signed pointer from a file-producing agent. The uploader reads up to 4 MiB per part, verifies the SHA-256 checksum and only then finalizes the share. Text and Base64 inputs are held in memory. Unsigned pointers are rejected.

The output contains `downloadUrl`, `fileName`, `fileSize` in bytes and `keepForDays`. Reference the link as `{{ downloadUrl }}` in the next agent. Share any password separately.

## FileFerry Get Credits Agent

Runs daily by default. It emits `remainingStorageByteDays` and `remainingBandwidthBytes`. A 1 MiB file kept for 3 days needs 3,145,728 byte-days. Use a Trigger Agent to alert when a balance runs low.

## Test and package

With Docker Compose, run from this checkout:

```sh
docker compose run --rm tests
docker compose down --volumes
```

This builds and installs the gem in Huginn, runs migrations on a temporary MySQL database, imports the example and executes jobs synchronously. FileFerry HTTP responses are simulated on an internal Docker network. The suite needs no account, exposes no ports and uses no credits. The database is ephemeral.

To build the release archive with RubyGems:

```sh
gem build huginn_fileferry_agent.gemspec --strict
```

## License

[MIT](LICENSE).
