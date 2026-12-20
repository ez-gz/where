# where

Where are my things? A native iOS app for knowing where your clothes (and later, everything else) are. SwiftUI + SwiftData, synced privately through iCloud.

## What's in v0.1

- **Opens on your places and wardrobe**, with one field at the top. Typing filters your things live. Pressing Search reads the sentence:
  - "my Burberry jacket is at my grandparents'" → moves it (or adds it, with a sheet for a photo)
  - "6 pairs of black socks are in the dresser" → a bundle of 6
  - "my trench coat is here" → wherever you've said you are
  - "where's my trench coat?" → place, spot and photo
  - "how many socks do I have?" · "what's at grandma's?"
  - "I lost 2 pairs of black socks" · "found my black socks" · "what's missing?" · "what's unplaced?"
  - "got rid of my old hoodie"
  Anything that changes your data shows a card first, so nothing happens until you tap.
- **Places and spots**: places (Home, Grandparents' house…) with spots inside (closet, dresser). Home is made on first launch and is an ordinary place. Places have "also called" names, so "grandma's" can land on "Grandparents' house". Deleting a place leaves its things **unplaced**, not deleted, and tells you how many first.
- **Wardrobe**: 22 clothing categories with icons and counts, plus a generic "Things" category for later. Each category is a photo grid, or a flip-through view with a scrubber.
- **Bundles and missing**: an item can be one piece or a bundle ("black socks ×6"). Mark some or all of it missing; missing ones show on the Missing list until found or written off.
- **One editor sheet** for add and edit: take a photo, choose one, or skip; name, category, place, spot, count, missing, notes, delete.
- **Siri, Shortcuts, Spotlight**: "Where's my trench coat in where", "Move my trench coat in where". On device, no Apple Intelligence needed.
- **Apple Intelligence (optional)**: on iOS 26 phones that have it, the on-device model gets a turn when the built-in parser isn't sure. On every other phone (like an iPhone 14 Pro) the built-in parser does the work by itself.

Not in v0.1 on purpose: colours, brands, seasons and outfits (a later "outfit planner" on the same data) and move history.

## Build and run on your iPhone

You need a Mac with Xcode 16 or newer (Xcode 26 to get the Apple Intelligence path; older Xcode builds fine without it).

1. Install XcodeGen once: `brew install xcodegen`
2. In this folder: `xcodegen generate`, then `open Where.xcodeproj`
3. Select the **Where** target → **Signing & Capabilities** → choose your Team.
4. If Xcode says the bundle ID or iCloud container is taken, change both to something of yours:
   - `PRODUCT_BUNDLE_IDENTIFIER` in `project.yml` (now `com.ezgz.where`)
   - the container in `project.yml` under `entitlements` and in `Where/App/PlaceSharing.swift` (now `iCloud.com.ezgz.where`)
   then run `xcodegen generate` again.
5. Plug in your phone, pick it as the run destination, press Run.

### iCloud sync

The project already asks for the iCloud (CloudKit) and Push capabilities. With a paid Apple Developer account, Xcode registers the container the first time you build with your team. Check in **Signing & Capabilities → iCloud** that CloudKit is ticked and the container `iCloud.com.ezgz.where` is ticked (press ↻ if it's red).

- Sign in to iCloud on the phone. Data syncs to every device on the same Apple ID.
- Before using CloudKit in a TestFlight/App Store build, deploy the development schema to production in the [CloudKit console](https://icloud.developer.apple.com/) (Schema → Deploy Schema Changes). Apple rejects `cktool` imports to production.
- **Free Apple account?** It can't use iCloud. Delete the `entitlements:` block from `project.yml`, regenerate, and the app runs with storage on the phone only. It switches to local storage by itself if iCloud isn't available.

The schema is tracked in `cloudkit/schema.ckdb`. With a CloudKit management token saved using `xcrun cktool save-token`, run `scripts/cloudkit-schema.sh validate` to check it, or `scripts/cloudkit-schema.sh import` to validate and import it into development. Export the current server schema for comparison with `scripts/cloudkit-schema.sh export development /tmp/where-development.ckdb` (or use `production` to inspect the deployed version). The script defaults to the Where team and container; set `CLOUDKIT_TEAM_ID` and `CLOUDKIT_CONTAINER_ID` to override them.

The initial schema was derived from the SwiftData models and Apple's Core Data mapping documentation. It has passed CloudKit schema validation, but a SwiftData schema-initialization run and cross-device sync have not yet verified it. Validate future model changes against SwiftData's generated schema before deploying them to production; CloudKit production schemas are additive.

### Invite someone to a place

Open a place, choose **… → Invite by link**, then use **Share invitation link** to send the link or copy it. Anyone with the link and an iCloud account can edit that place, including its spots, items, and photos. They don't get access to other places or unplaced items. Use **Manage access** to stop sharing.

On an iPhone with where installed and iCloud signed in, open the link. The place appears under **Places** and is marked **Shared with you**. Edit it from its place details; it stays separate from your private inventory and Siri/Shortcuts. Both devices sync changes while where is open. Changes to different fields merge; if the same field changes on both devices before syncing, the first saved change wins. Very large places may need fewer photos before they can sync.

**Before testing on TestFlight or releasing:** import the updated schema into CloudKit Development (`scripts/cloudkit-schema.sh import`), then deploy it to Production in CloudKit Console. Test with two iPhones signed in to different iCloud accounts: send and open a link with where closed, reopen the link with where running, edit a spot and item on both phones, then stop sharing and check that the place disappears for the recipient.

## Mac companion and MCP

WhereMac is a small native macOS 14+ companion for the private iCloud inventory.
The companion's stdio MCP server is packaged in [`mcp/`](mcp/), including its
dependency lock and a Daemons entry for the local ZOS bridge.
For signing, Shortcuts setup, the local stdio server, and connecting it to
ZOS/ChatGPT, see the [Mac handoff](docs/HANDOFF-where-mcp.md).

## Tests

`⌘U` in Xcode, or:

```
xcodebuild test -project Where.xcodeproj -scheme Where -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
```

`WhereTests/` covers the sentence parser (moves, aliases, spots, new places, bundles, "here", find, count, lost/found/delete) and the item model (bundles, missing, deleting a place, splitting a bundle). GitHub Actions runs the same build and tests on every push to `main` (`.github/workflows/ci.yml`; no secrets or Apple account needed).

## Layout

```
Where/
  App/WhereApp.swift            app entry, iCloud container, first-launch Home
  Models/                       Place, Spot, Item (SwiftData, CloudKit-safe), ItemCategory
  Parsing/TextKit.swift         normalizing, plural stemming, fuzzy matching
  Parsing/WhereParser.swift     the built-in sentence parser (pure Swift, unit tested)
  Parsing/IntelligenceSupport   optional Apple Intelligence step (FoundationModels)
  Parsing/CommandEngine.swift   runs the parser against your data and applies changes
  Intents/WhereIntents.swift    Siri / Shortcuts: find item, move item
  Views/                        home, result card, wardrobe, category, places, editor sheet
WhereTests/                     parser and model tests
project.yml                     XcodeGen spec (the .xcodeproj is generated, not committed)
```

## How the parser works

1. Normalize: lowercase, expand "where's", drop possessives ("grandma's" → "grandma"), join "t-shirt".
2. Spot the kind of sentence from its opening ("where", "how many", "what's at", "lost", "found", "got rid of") or its shape ("… is at …", "… is here").
3. For "X is at Y", try each preposition as the split. A split right after "is/are" wins; otherwise the first split whose right side names one of your places or spots.
4. Match Y against your places, spots and their other names with typo-tolerant word matching. Unknown words next to a known place become a new spot there ("the coat rack at home"); an unknown place becomes a new place.
5. Match X against your items. Close match → move it. Otherwise it's new, and its category comes from the last clothing word ("blue linen collared shirt" → Shirts).
6. Show a card. Nothing changes until you tap.
