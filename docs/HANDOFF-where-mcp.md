# Where MCP: finish setup on my Mac

Copy the content below into a coding agent on the Mac that should host the
bridge. It needs a logged-in macOS desktop session and access to this checkout.

---

Please finish and verify Where MCP on my Mac. Work in the `ez-gz/where` checkout
with the WhereMac changes. Ask me to do Apple ID, keychain, Shortcuts permission,
ZOS approval or ChatGPT sign-in steps directly; never ask me to paste tokens or
passwords into chat. Don't publish an app, change the CloudKit schema, or write
to my inventory before confirming with me.

1. **Build and launch with Apple Development signing.** I’ll sign into iCloud
   on the Mac with the Apple ID I use for where on my iPhone, and into Xcode
   with access to team `9G57J2JMF7`. Install XcodeGen and uv if missing. From
   the repo root run:

   ```sh
   xcodegen generate
   xcodebuild build -project Where.xcodeproj -scheme WhereMac \
     -destination 'platform=macOS' -derivedDataPath DerivedData/where-mac \
     -allowProvisioningUpdates
   ```

   In Xcode (or the developer portal if needed), verify that automatic signing
   for the macOS bundle ID `com.ezgz.where.mac` provisions the existing
   `iCloud.com.ezgz.where` container with CloudKit and Push Notifications.
   For ongoing use, copy the resulting `WhereMac.app` from
   `DerivedData/where-mac/Build/Products/Debug/` to my user Applications folder
   and launch that copy. Keep only one installed copy registered with Shortcuts.
   The status must say **Private iCloud store configured**, not **LOCAL ONLY**.
   This status verifies configuration, not sync. Compare counts and a known
   item with my phone before writing. Confirm that both devices use the same
   CloudKit environment: an Apple Development build normally uses Development,
   while TestFlight and App Store iPhone builds use Production. If the phone
   uses Production, test with a distribution build provisioned for Production,
   or use a matching pair of signed development builds with test data first.
   An empty Mac store on a different environment is not evidence of sync.

2. **Create the Shortcut once in the Shortcuts app.**
   - Create a new shortcut, name it exactly **Where MCP**, and open its editor.
   - Add **Get Text from Input**. Set the input variable to **Shortcut Input**
     (right-click or Control-click the input parameter to choose a variable).
     If the input header appears, accept **Files**, and don't configure it to
     ask for input when run from the CLI.
   - Add **Where MCP Request** from the WhereMac app actions. Set **Request
     JSON** to the **Text** magic variable from the preceding action. If the
     app action is missing, check that the signed app has been opened, then
     quit and reopen Shortcuts.
   - Add **Stop and Output** and set its output to the result magic variable
     of **Where MCP Request**. Don't add a dialog or a formatting action.
   - From Terminal, test the exact CLI invocation below and handle any
     permission prompts. Select **Always Allow** if offered.

   ```sh
   (
     umask 077
     d="$(mktemp -d)"
     trap 'rm -rf "$d"' EXIT
     printf '%s' '{"version":1,"operation":"list_items","arguments":{"limit":1}}' > "$d/request.json"
     touch "$d/response.txt"
     /usr/bin/shortcuts run 'Where MCP' --input-path "$d/request.json" \
       --output-path "$d/response.txt" --output-type public.plain-text &&
       jq '{version, store, error, itemCount: (.items // [] | length)}' "$d/response.txt"
   )
   ```

   Expect version 1, store `cloudkit_configured`, and no error. If checking an
   unsigned build with synthetic data only, add `"allowLocalOnly":true` to the
   JSON request (or run the MCP server with `--allow-local-only`). Never use
   that option in the ZOS LaunchAgent.

3. **Install the stdio MCP server and ZOS LaunchAgent.** If the LaunchAgent is
   already loaded, stop it first with
   `launchctl bootout gui/$(id -u)/dev.lowercaselabs.zos-device.where`.
   Run `./scripts/install-where-mcp.sh --zos` as my login user (not sudo).
   On my existing ZOS host, open **/admin/modules → Runs on your machine**, add device
   slug `where`, and copy the one-time token directly into
   `~/.zos-device/where.toml` (`chmod 600`). Set its URL to my host's
   `wss://…/actuator` endpoint; preserve the installed absolute command.
   If an old `zos-device` lacks `install`, update it to ZOS v3.4.0 or newer.

   **Keep the LaunchAgent stopped until ZOS access is restricted.** Add (or
   refresh) my ChatGPT custom MCP connector at the hosted ZOS HTTPS `/mcp`
   endpoint and let me complete OAuth so you can identify the intended client
   in ZOS. In **/admin/policy → Pattern rules**, add `where_*` → **deny** for
   **All clients**. Check for existing rules that override this denial,
   including broader per-client grants, and make sure no other client can
   access these tools. For only my intended ChatGPT client, add
   **allow** rules for the five read tools listed below and **ask (require
   approval)** rules for `where_create_item` and `where_move_item`. Don't
   replace those write approvals with **allow** if the client's trust settings
   hide approval-gated tools.

   Only then run the printed `launchctl bootstrap` command from the same
   login session. No catalog entry or inbound port on the Mac is needed. If
   remote calls hang, check for Shortcuts permissions in the GUI session and check
   `~/Library/Logs/zos-device-where.err.log` without exposing inventory or
   tokens. This bridge doesn't need Full Disk Access.

   To show the bridge as **Where MCP** in the local Daemons app, copy the
   included entry after running the installer:

   ```sh
   mkdir -p ~/.daemons
   cp -n mcp/where.daemons.json ~/.daemons/where.json
   ```

   This entry uses the existing `where` LaunchAgent. Start it from Daemons
   only after checking the ZOS policy above.

4. **Verify in ChatGPT.** Refresh tool discovery if needed and start in text
   chat. Confirm other ZOS clients cannot discover the Where tools. Call
   `where_list_places`, `where_list_spots` with a place ID,
   `where_list_items`, `where_search_items`, and `where_get_item` with a known
   item ID. Verify the location on the phone and report only shape/counts in
   logs. With my approval, use `where_create_item` to create one clearly
   named test item and `where_move_item` to move it using an existing place
   or spot UUID. Check it on the phone, then make one iPhone-side edit to
   confirm sync back to the Mac. Clean up the test item in the iPhone app
   after confirmation; MCP deliberately has no delete tool. If a write times
   out, check search before retrying: a timeout does not prove it didn't save.
   Finally try a read in my actual Voice Mode session. If that mode doesn't
   expose custom MCP tools, record that as a ChatGPT limitation separately
   from a working text connector.

The bridge is available when my Mac is awake, online, and logged into this
desktop session. Only my private inventory is covered; places shared *with*
me through an invite use a different store and aren't exposed. Report what
worked end to end and exactly which signing, permission, and account steps
still need me. Do not paste item names, notes, IDs, or tokens into the report.
