# agent-browser plugins

## rbw

The shared agent-browser config registers `rbw` with `credential.read` and
launches `$HOME/.agent-browser/plugins/rbw.py`.

Uses the default rbw profile. The rbw wrapper opens a locked vault with the session key that `rbw-session init` stored. Pass the exact vault item name with `--item`. The HTTPS login URL must match an eligible stored URI.
Without `--url`, the first eligible URI in vault order is used.

```sh
rbw unlock
agent-browser auth login inu-lib --credential-provider rbw \
  --item '<vault item name>' --url https://lib.inu.ac.kr/login
```

Credentials pass directly to `auth login`; do not invoke credential resolution for display.

## transfer

Unlock the default vault with `rbw unlock`. The `neko-rustfs-client` item
holds the S3 access key as its username, the secret key as its password, and
`https://s3.mulatta.io` as its URI.

```sh
agent-browser --json plugin run transfer transfer.list --payload '{"area":"downloads"}'
agent-browser --json plugin run transfer transfer.pull --payload '{"name":"file.pdf","output":"/absolute/path/file.pdf"}'
agent-browser --json plugin run transfer transfer.push --payload '{"input":"/absolute/path/file.pdf","name":"file.pdf"}'
```

After a browser download completes, wait for the final filename to appear in
`transfer.list` before pulling. After a push, `browserPathReady: false` means
the worker still needs to publish the file to Chromium staging. Wait for the
worker before passing `browserPath` to `agent-browser upload`.

Local paths must be absolute and contain no symlink components. Transfers
are limited to 5 GiB and do not overwrite existing files.

### Long transfers

Use `transfer.start` when a transfer may exceed the synchronous command's
44-second HTTP deadline. The worker allows 10 seconds to connect and stops
if the transfer stays below 1 byte per second for 15 seconds. Generate a
job ID once and keep it for retries.

```sh
job_id=$(python3 -c 'import uuid; print(uuid.uuid4())')
agent-browser --json plugin run transfer transfer.start --payload \
  "{\"jobId\":\"$job_id\",\"direction\":\"pull\",\"name\":\"file.pdf\",\"output\":\"/absolute/path/file.pdf\"}"
agent-browser --json plugin run transfer transfer.status --payload \
  "{\"jobId\":\"$job_id\"}"
```

For an upload, use `"direction":"push"` with the same `input` and optional
`name` as `transfer.push`. If you lose the start response, submit the same
request with the same ID. You can check its status from any browser session
on the same host under the same user account.

Read `data.state` in the response.

| State             | Meaning                                                                                                                                                                   |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `running`         | The worker is still active. Query the same job again.                                                                                                                     |
| `succeeded`       | `data.result` contains the usual pull or push result, including `bytes` and `sha256`. A successful push still needs the Neko worker to copy the file to Chromium staging. |
| `failed`          | The transfer failed. `data.error` gives the reason.                                                                                                                       |
| `outcome_unknown` | The worker stopped before recording its result, or the upload reply was lost. Check the destination before starting another transfer.                                     |
