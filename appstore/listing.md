# App Store draft

Paste these into App Store Connect. The limits are checked by `scripts/check-listing.py`.

## Name (30)
BoxApp: Home Inventory

## Subtitle (30)
Find anything, box by box

## Promotional text (170)
Pick a box, take photos, done. BoxApp remembers what is where, with no account and no server. Add your own AI key and it fills in names and descriptions for you.

## Keywords (100)
storage,organizer,moving,boxes,qr,label,garage,attic,belongings,homebox,catalog,stuff,tracker

## Description (4000)
Which box is the drill in? BoxApp knows.

Choose a container, photograph what goes into it, and carry on with the next thing. BoxApp keeps track of what you own and where it is.

QUICK TO FILL
• Choose a box once, then keep taking photos
• Turn on "One photo per item" and never tap Done
• Fill in names right away, or later from the Inbox

EASY TO FIND
• Search everything, or show one category
• Browse room by room, shelf by shelf, box by box
• Put boxes inside other boxes and move them with everything in them

QR LABELS
• Print a label for any box, on A4 or a label printer
• Scan it with the camera to see what is inside without opening the box

AI, IF YOU WANT IT
• With your own API key for Claude, OpenAI or Privatemode, BoxApp suggests names, descriptions, quantities and categories from your photos
• One photo of several things can become several items
• Nothing is sent unless you add a key and agree. The service may charge you for its use

YOURS
• No account, no ads, no tracking
• Works offline, with everything stored on your phone
• Optionally connects to your own Homebox server

BoxApp is an independent app and is not affiliated with Homebox, Anthropic, OpenAI or Edgeless Systems.

## What's New (4000)
First release.

## Other fields

| Field | Value |
|---|---|
| Bundle ID | `app.boxapp.ios` |
| SKU | `boxapp-ios` |
| Primary language | English (U.S.) |
| Category | Productivity; second: Lifestyle |
| Price | your choice; the draft assumes free |
| Support URL | https://github.com/zefir6/boxapp/issues |
| Privacy policy URL | https://github.com/zefir6/boxapp/blob/main/PRIVACY.md |
| Copyright | 2026 and your name or company |

## Suggested App Privacy answers

You are responsible for these answers, so check them.

- Do you or your partners collect data? **Yes**. You receive nothing, but photos go to the AI service a user chooses, so declaring it is the careful answer.
- **Photos or Videos**: used for App Functionality; linked to the user (it is their own AI account); not used for tracking.
- Nothing else.

This matches `BoxApp/PrivacyInfo.xcprivacy`.

## Age rating
Answer "No" or "None" to every content question. There is no web browsing, no user-to-user contact and no public content.
If asked about AI features: photos are described in text, only with the user's own key.

## Encryption
App Store Connect asks this for each build. BoxApp uses HTTPS from the system, **and** the Privatemode SDK brings its own
encryption (standard algorithms). So do not answer "none": choose *standard encryption algorithms instead of, or in
addition to, using or accessing the encryption within Apple's operating system*, and follow the questions from there.
Making the app available in France can require an extra document.

## Notes for App Review
BoxApp works fully without an account, a server or any key. To try it:
1. On Browse, tap "New container" and name it, for example "Box 1".
2. Open it and tap the camera button to photograph something, then tap Done and type a name.
3. The item appears under Items, where it can be edited or deleted.

AI recognition is optional and uses the user's own API key (Settings > AI recognition). Before anything is sent, the app names the company that receives the photos and asks for permission. Homebox is optional, self-hosted software; no server is needed for the review.

## Screenshots
`appstore/screenshots/`, made by `scripts/appstore-screenshots.sh` for the 6.9-inch iPhone. The item pictures are simple
drawings; photos of real things would look better.
