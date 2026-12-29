# BoxApp

iOS app for getting things into [Homebox](https://homebox.software) quickly: pick a container, keep shooting,
and let AI fill in names, descriptions and categories.

## Run it

Needs Xcode and `brew install xcodegen`.

```sh
echo 'DEVELOPMENT_TEAM = YOURTEAMID' > Config/Local.xcconfig   # only needed for a real iPhone
xcodegen generate && open BoxApp.xcodeproj
```

Debug builds copy `.env` into the app to prefill the connection, so treat a Debug build as containing your keys.
Release builds never include it; enter the details under Settings.

| `.env` key | |
|---|---|
| `HOMEBOX_URL`, `HOMEBOX_API` | Homebox 0.27 or newer, and an API key |
| `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `PRIVATEMODE_API_KEY` | optional, any of them; can also be entered in Settings |

## How it works

1. **Capture**: photos taken before tapping *Done* form one item. *Several items* splits a photo into one entry per object.
2. **Inbox**: AI suggestions arrive in the background. Correct them, or tap *Save all*.
3. **Sync**: containers and categories are fetched, new containers and items are uploaded. Everything is stored on the
   phone first, so it works offline, and interrupted uploads resume without duplicates.

Containers are Homebox locations (they nest); categories are Homebox tags.

Privatemode is used through its proxyless API: data is processed in encrypted memory, but without their proxy or SDK the
app cannot verify that by attestation, so you trust Privatemode's zero-retention policy.

## Extending

- Another inventory app: implement `InventoryBackend` (`BoxApp/Core/InventoryBackend.swift`) and add a `BackendKind` case.
- Another AI: add an `AIProvider` case (`BoxApp/AI/AIProvider.swift`). OpenAI-compatible services can reuse `ChatCompletionsRecognizer`.

## Tests

`./scripts/test.sh` runs everything against a disposable Homebox in Docker and a fake AI. It never touches the server in `.env`.
