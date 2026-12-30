# Fossip for iOS

Native SwiftUI client for the Fossip self-hosted podcast server.

## Open in Xcode

Open `Fossip.xcodeproj`, select the `Fossip` scheme and an iPhone simulator, then run. The project targets iOS 17 and has no third-party dependencies.

Most of the app lives in the local Swift package [`clients/apple/FossipKit`](../../FossipKit), which the Mac app in [`clients/apple/macos`](../../macos) uses too: the API client, models, player, media cache, and every screen. This folder holds only what is specific to iPhone: the app entry point, the tab bar, and CarPlay. Xcode resolves the package through the project; there is nothing to fetch.

For a physical iPhone, keep the **Fossip** scheme selected and use automatic
signing with your own team, including a Personal Team. Its Debug and Release
configurations do not request the restricted CarPlay entitlement. The separate
**Fossip CarPlay** scheme opts into CarPlay signing; use it only with an approved
developer team and matching profile as described below.

The first launch asks for a server URL and optional Fossip credentials. Connection details are stored in Keychain, and the active hostname is shown under **System**. HTTP servers are supported for private self-hosting, but HTTPS is strongly recommended because credentials, session cookies, and playback state otherwise travel in plaintext. If a backend restart invalidates its in-memory session, the client automatically signs in again and retries the protected request.

## MVP scope

- A bottom tab bar with the web client's five areas: **Listen**, **Library**, **Play History**, **Discover**, and **System**. Listen carries an Inbox count badge. Outside Listen, a floating mini player shows the loaded episode with play/pause and +15 seconds; tapping it returns to Listen.
- Listen: a Now Playing card whose artwork opens full screen on tap, with a draggable scrubber, ±15-second seeking, a speed/notes/podcast/played action bar, and a confirmation before marking as played; expandable Inbox and Up Next rows with queue, play, archive, show-note, and go-to-podcast actions; compact one-line empty states
- Show notes open in a resizable sheet rather than inline in the list
- Chapters: when the server has found chapters for the Now Playing episode, the card shows the current chapter, previous/next chapter buttons beside ±15 seconds, and a **Chapters** action that opens a list which seeks on selection and links to each chapter's publisher URL. Hidden (advertisement) chapters are left out. Chapters are requested when the Now Playing card shows an episode and polled for about a minute while the server is still looking them up.
- Library: Podcasts (your subscriptions) with live search across podcast names, episode titles and show notes (archived episodes included, title matches first), Recent with its own search that filters the newest-first list by episode title, show notes or podcast, and Status, which lists every feed's refresh health (failing feeds first, with a plain-language error, the raw message under Technical details, and Refresh Now), last check and success, newest episode, episode count, speed and subscribe date, filtered by All feeds, Needs attention, Refresh failed, Quiet for 90 days or Not checked yet (each with its count), and searchable by podcast name or feed address on the device, and Statistics with the library counts as tiles and the library trivia (moved from System); adding a podcast by feed URL, refreshing all feeds, and OPML Import/Export (file picker upload with server-side progress, and a share-sheet export)
- Subscription pages with the podcast's playback speed, paged episode history and per-episode play, Up Next, archive, mark-as-played, and show-note actions (menu, long press, or swipe)
- Unsubscribe from a subscription page after a confirmation dialog: the server deletes the podcast's episodes, playback progress and chapters, the app stops a loaded episode of it and deletes its cached artwork and audio
- Play History: the 20 most recently played episodes with when each was last played
- Discover: the server's podcast directory with search, trending shows, a details sheet and subscribing in place. The bookmark on a result, or **Save for later** in its details, puts the show on the server's saved list without subscribing; **Saved for later**, the first row of Discover, lists those shows with subscribe, details and the bookmark to remove one. The list is the same on the web and the Mac. Against a server from before the saved list, the bookmark is left out.
- Five-second playback synchronization
- Immediate Up Next removal after a completed playback update is accepted by the server
- The loaded Now Playing episode is hidden from Up Next before completion without changing its server-owned queue state
- System: this device's server, last sync, **Sync Now** (succeeds only after the latest Home response is received, decoded, and applied), and Disconnect; the server's library statistics, runtime, read-only effective configuration, and recent network events
- Last sync shows the last successful library refresh or playback sync. A failed sync replaces it with the latest error until a subsequent sync succeeds. Status is kept for the current connection in memory and resets on disconnect or app restart; media downloads and playback-speed changes do not update it.
- Automatic server refresh whenever the app becomes active. Inbox and Up Next reload, and a paused Now Playing episode adopts the server's position and playback speed or clears if it was completed on another client. Active local playback is not restarted or repositioned by the refresh.
- Cached artwork for active episodes and automatic Up Next audio downloads over Wi-Fi or cellular
- Offline playback from cached audio: an episode whose audio is downloaded starts when the server does not answer within three seconds. After a launch without the server, Listen shows the Inbox and Up Next it last received. Progress and completions the server has not accepted are kept on the device, also when the app is quit, and are sent on the next refresh unless the server has newer progress. When an episode ends offline, choose the next one yourself; Up Next advances by itself only with the server
- Cached artwork and audio are deleted when their episode is archived. A cached file that will not play is deleted and the episode continues from the publisher's audio; a download keeps running across refreshes and stops only when its episode leaves the inbox and Up Next
- A System offline-cache overview listing every cached file, its episode, and its size
- Background audio, Now Playing metadata and lock-screen controls
- CarPlay audio templates for Up Next and Inbox, with shared playback and system Now Playing controls (requires Apple's CarPlay audio entitlement)
- Play on an episode that has been paused for more than a few seconds (in the app, on the Lock Screen, or from a headset) first asks the server where it is, so it continues where another device stopped, or leaves Now Playing if it was finished there; without an answer within three seconds it plays from the position the phone has
- An episode that ends while the phone is offline is marked played as soon as the server is reachable again (on the next refresh, or when you tap Play)
- Play/pause controls follow AVPlayer state and audio interruptions. If another app takes audio control, Fossip stays paused until you explicitly resume; returning to the app does not take audio back.

Library management, Archive, Recent Published, Play History and OPML remain web-only in this milestone.

## CarPlay

The CarPlay scene and the SwiftUI phone scene use one process-wide `AppModel`
and `PlayerController`. CarPlay can launch the app without first opening the phone
UI. Its root presents **Up Next** and **Inbox** tabs and installs before any server
refresh. Connecting or activating the CarPlay scene refreshes the existing API
state; it does not start playback automatically or post unchanged paused playback.

Selecting an episode uses the same Play Now action as the phone: fetch the latest
episode position and subscription speed, start the shared player, then show
Apple's Now Playing template. Selecting Inbox content does not enqueue it. The
Now Playing **Up Next** button opens the upcoming queue, excluding the loaded
episode just as the phone does. Sync and Now Playing are also available from the
list navigation bar. **More episodes** and **Previous** page within the system's
list-item limit without changing server queue order.

Now Playing has up to three buttons of its own while an episode is loaded:

- **Speed** shows the current speed, also while paused, and opens a list with the
  same speeds as the phone, the current one checked. Choosing one returns to Now
  Playing. The speed is saved for the podcast; when the server does not accept it,
  the previous speed returns and an alert says so.
- **Mark as played** asks for confirmation, like the phone. Playback then stops, the
  episode is archived, and the display returns to Up Next and Inbox; the next
  episode does not start by itself. When it fails, an alert says so and the episode
  stays loaded, paused.
- **Next chapter** is there only when the episode has listed chapters, and appears
  when they arrive later. In the last chapter it is dimmed. Chapters are requested
  while CarPlay is connected and an episode is loaded, and polled for about a
  minute, as on the phone; Sync, or returning to Fossip on the car display, asks
  again if no final answer came.

An unconfigured app asks for setup on the iPhone while parked. Empty lists show
loading or sync-error messages as appropriate; already loaded lists remain
browsable after a failed refresh and are labeled as stale. Failed episode
selection displays an alert and ends the selection spinner. Disconnecting CarPlay
cancels display-owned work and removes observers without stopping ongoing phone
audio. A canceled selection also cancels its own pending audio-session activation,
and newer selections invalidate older media lookups even when resuming the current
episode. Cached playback already loaded by the phone can continue, but selecting a
different episode still requires a successful API read. The service must be
reachable from the phone while away from home; CarPlay does not change credentials
or expose your server publicly.

This MVP does not add Siri media intents, artwork on the car display, queue
editing, server setup, or show notes in CarPlay.
Configure the server and manage the library on the phone while parked.

### Entitlement and signing

1. Request the **CarPlay Audio** entitlement through [Apple's CarPlay application
   form](https://developer.apple.com/contact/carplay/). Approval is separate from
   implementing the interface.
2. Enable the approved capability for your app's identifier in Certificates,
   Identifiers & Profiles. The repository's default bundle identifier is
   `org.rogierlommers.fossip`; use the identifier associated with your own account
   if building under a different team.
3. Select the **Fossip CarPlay** scheme and set your own team if you are not
   building with the repository's.
   - **CarPlay Release** (Profile and Archive) signs automatically: Xcode, or
     Xcode Cloud, gets a profile that contains `com.apple.developer.carplay-audio`
     once the capability is enabled for the identifier. An archive is signed for
     development; distributing it signs it again for App Store Connect.
   - **CarPlay Debug** (Run, Test and Analyze) signs manually. To run it on a
     phone, download a development profile with the entitlement and choose it for
     that configuration only.

   Leave the ordinary Debug and Release configurations on automatic signing
   without entitlements.

| Scheme | Run / Test / Analyze | Profile / Archive | App signing |
| --- | --- | --- | --- |
| Fossip | Debug | Release | Automatic; no CarPlay entitlement |
| Fossip CarPlay | CarPlay Debug | CarPlay Release | Debug manual, Release automatic; CarPlay audio entitlement |

Both schemes build the same app and use the same bundle identifier, so installing
one replaces the other rather than creating a second app. Selecting a scheme does
not select your Apple developer team or generate an approved profile.

The scene manifest registers `CarPlaySceneDelegate` under
`CPTemplateApplicationSceneSessionRoleApplication` and enables multiple scenes.
The phone's `WindowGroup` stays SwiftUI-managed. No separate application target,
server endpoint, or persistence schema is required.

Simulator build/unit tests can validate the code without an approved device
profile; they do **not** establish entitlement approval or actual CarPlay UI
behavior. Use the ordinary **Fossip** scheme while awaiting approval; no local
entitlement edits are needed. It retains the CarPlay code but will not appear as a
dedicated CarPlay app. Select **Fossip CarPlay** after provisioning is ready.

See Apple's [development setup](https://developer.apple.com/documentation/carplay/preparing-your-ios-app-for-carplay-development)
and [scene/template guide](https://developer.apple.com/documentation/carplay/building-your-apps-initial-carplay-interface).

### Validation

Run the existing simulator build and unit tests. The app's own tests cover CarPlay and the scene setup; the tests of the shared code belong to the FossipKit package and run separately:

```sh
xcodebuild -project clients/apple/ios/Fossip.xcodeproj -scheme Fossip -sdk iphonesimulator -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build
xcodebuild -project clients/apple/ios/Fossip.xcodeproj -scheme Fossip -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test
(cd clients/apple/FossipKit && xcodebuild -scheme FossipKit -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test)
python3 clients/apple/ios/scripts/check-signing.py
```

The signing check resolves all four device build configurations and validates
scheme action mappings without creating profiles or installing on a phone. To
compile the opt-in variant on an iPhone simulator, use `-scheme 'Fossip CarPlay'`;
its Run/Test configuration is CarPlay Debug, and Archive uses CarPlay Release.

For actual CarPlay validation on iOS 27+, Apple requires a connected iPhone and
the Mac **CarPlay Simulator** app, not the iPhone Simulator used for unit tests.
Select **Fossip CarPlay**, build/run the approved signed app on your connected iPhone, then open **Device
Hub → Device → CarPlay Simulator**. If the option is missing, download CarPlay
Simulator from [Additional Tools for Xcode](https://developer.apple.com/download/all/?q=additional%20tools%20for%20xcode).
See [Apple's testing instructions](https://developer.apple.com/documentation/carplay/testing-your-app-in-carplay-simulator).

Check in CarPlay Simulator and then a real vehicle/head unit, while parked:

1. Launch with no server configured: both tabs direct setup to the iPhone. Connect
   through the phone and verify the lists become available in the car.
2. Launch from CarPlay with the phone UI closed: verify the root appears promptly,
   refresh completes, and existing paused playback is not overwritten or resumed.
3. Select an episode from each tab: verify title, server position, feed speed,
   play/pause, and ±15-second remote seeking. Return to the phone and confirm it
   reflects the same playback; complete a queued episode and confirm advancement.
   Choose a speed while playing and while paused: verify the audio, the speed the
   button shows (also legible at arm's length), and the speed on the phone. Change
   it on the phone and load an episode of another podcast: the button follows.
   Skip through the chapters up to the last one, and load an episode without
   chapters: the button disappears. Mark an episode as played, canceling first.
4. Open Now Playing's Up Next button repeatedly, select another episode, and
   navigate back. Verify no duplicate-template or navigation-depth errors.
5. With a library larger than the list limit, use More episodes and Previous;
   verify order remains unchanged. Check different display sizes, light/dark
   appearance, and touch/rotary controls.
6. Lose server connectivity: check empty-list error messages, stale loaded lists,
   selection failure, and recovery through Sync. Already loaded cached audio
   should continue, and selecting another downloaded episode should start it after
   at most a few seconds; an episode that is not downloaded reports an error.
7. Disconnect/reconnect CarPlay during playback and during an episode request:
   ongoing audio should continue, canceled requests should not start an old
   selection, and reconnection should install a fresh interface. Also sign out on
   the phone while the car is connected and verify setup replaces the library.

## Playback handoff checks

After changing lifecycle or audio-session handling, also check on a physical iPhone:

1. Pause a loaded episode, background Fossip, then mark it played in the web client. Return to Fossip: the episode should disappear from Up Next and Now Playing without undoing the web completion.
2. With Fossip paused in the background, change the episode position or feed speed in the web client. Return to Fossip: paused Now Playing should adopt the server values.
3. Play an episode, start audio in another app, then return to Fossip. The control should offer Play, remain paused, and resume only when tapped. Repeat after manually pausing Fossip before starting the other app.
4. Background and foreground Fossip while it continues playing: playback should continue without a restart or seek.
5. Pause an episode, lock the phone, play it further in the web client and pause there. Press Play on the Lock Screen: playback should continue from the web position. Repeat in airplane mode: it should start from the phone's position after a short wait.
6. Unplug headphones while an episode plays: the web client should show the episode paused at that position after its next refresh.
7. Let an episode end in airplane mode, then turn the network back on and open Fossip: the episode should leave Up Next and the next one should be loaded, paused.
