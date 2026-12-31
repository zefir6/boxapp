# BoxApp

iOS and Android app for keeping track of your things: pick a container, keep shooting, and let AI fill in names,
descriptions and categories. It works on its own, or with a [Homebox](https://homebox.software) server.

## Run it

### iOS

Needs Xcode and `brew install xcodegen`.

```sh
echo 'DEVELOPMENT_TEAM = YOURTEAMID' > Config/Local.xcconfig   # only needed for a real iPhone
xcodegen generate && open BoxApp.xcodeproj
```

### Android

Runs on Android 9 or newer. Building needs the Android SDK and Java 17.

```sh
cd android && ./gradlew installDebug   # phone connected, USB debugging on
```

Or open `android/` in Android Studio. `./gradlew assembleRelease` makes a small build, which you sign with your own key.

### Keys

Debug builds copy `.env` into the app to prefill the connection, so treat a Debug build as containing your keys.
Release builds never include it; enter the details under Settings.

| `.env` key | |
|---|---|
| `HOMEBOX_URL`, `HOMEBOX_API` | optional; without them the app starts without a server. Homebox 0.27 or newer, and an API key |
| `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `PRIVATEMODE_API_KEY` | optional, any of them; can also be entered in Settings |

## How it works

1. **Capture**: photos taken before tapping *Done* form one item. *Several items* splits a photo into one entry per object.
2. **Inbox**: AI suggestions arrive in the background. Correct them, or tap *Save all*.
3. **Sync**: containers and categories are fetched, new containers and items are uploaded. Everything is stored on the
   phone first, so it works offline, and interrupted uploads resume without duplicates.
4. **Items**: everything on the server, newest first; search, sort by name, or show one category. **Browse** goes through
   it container by container. Tap *Inside* to move a container with its contents, or the pencil to rename it; on the
   list, press and hold one for the same. Both work offline too.

*Settings › Open the app with* picks the first screen. *One photo per item* sends every photo straight to the Inbox, without
*Done*. The AI starts as soon as something is in the Inbox; switch off *Recognise automatically* to start it yourself with
*Recognise all*, which also picks up photos taken before an AI key was entered.

The AI writes in the phone's language, unless you enter another one under *Settings › Language*.

**Without AI**: enter no key, or switch off *Settings › Use AI*. *Done* then opens the item for you to fill in. The + in the
Inbox adds an item without a photo.

**Without a server** (the default): containers, items and photos are stored on the phone (`LocalBackend`), where items can also be
edited and deleted. *Settings › Items are kept › In Homebox* connects a server and offers to move everything there. An
iPhone backup includes the inventory; Android's cloud backup includes it without the photos.

**QR labels**: switch on *Make a QR label* when creating a container, or tap the QR button in Browse for one or many
containers. Print them on A4 or a label printer, or share the PDF. The code is the container's Homebox address, so the
iPhone camera opens it directly. Without a server it is a `boxapp://` link that opens the app, and it keeps working after moving to Homebox.

Containers are Homebox locations (they nest); categories are Homebox tags.

### Privatemode

The app embeds [Privatemode's SDK](https://docs.privatemode.ai/reference/sdk/) and runs it in an invisible web view
(`PrivatemodeEngine`). It verifies their servers by remote attestation and encrypts photos on the phone; no proxy is
needed, and nothing is sent if verification fails. As in the SDK's default mode, the expected server configuration is the
manifest Privatemode currently publishes; it is not pinned.

The SDK (MIT, 29 MB) is downloaded at build time by `scripts/fetch-privatemode.sh`, pinned by version and checksum.

## Extending

- Another inventory app: implement `InventoryBackend` (`BoxApp/Core/InventoryBackend.swift`), add a `BackendKind` case and return it from `AppSettings.backend`.
- Another AI: add an `AIProvider` case (`BoxApp/AI/AIProvider.swift`). OpenAI-compatible services can reuse `ChatCompletionsRecognizer`.

## Tests

`./scripts/test.sh` (iOS) and `./scripts/test-android.sh` run everything against a disposable Homebox in Docker and a fake AI. They never touch the server in `.env`.
With `PRIVATEMODE_API_KEY` set in the environment it also tests real attestation and recognition.

## Icon

`scripts/make-icons.py` draws the iOS and Android icons from `BoxAPP-2.svg`. Run it after changing the logo.
