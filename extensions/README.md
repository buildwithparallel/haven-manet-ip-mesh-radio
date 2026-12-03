# Extensions

Extensions are add-on features for a working Haven mesh. Anyone can build one
and share it here for other Haven owners to install.

An extension runs on top of the mesh. It does not set the mesh up. You install
it on purpose, it comes with its own installer, and it can be removed without
leaving anything behind.

## Available extensions

| Extension | What it does | Runs on | Maintainer |
|---|---|---|---|
| [Parallel Toolchain](parallel-toolchain/README.md) | Phone web app on every node: live mesh view, reroute demo, range walk, push-to-talk, SDR | Gate and points: Haven 1, Haven 2, Heltec | Parallel |

## Where things go in this repo

| Folder | For |
|---|---|
| [`scripts/`](../scripts/README.md) | Setting up, checking and repairing the mesh itself |
| [`integrations/`](../integrations/) | Guides for connecting other systems to Haven: Reticulum, ATAK, ADS-B, Meshtastic |
| `extensions/` | Self-contained add-ons with their own installer, built by Parallel or the community |

## Rules for an extension

1. **Leave the mesh alone.** Don't change `wlan0`, `bat0`, `br-ahwlan`, the
   mesh ID, key or channel, or DHCP on the gate, unless that is the whole point
   of the extension and its README says so in the first lines. If the mesh stops
   routing, nothing else works. (The rule: if it's not in `br-ahwlan`, it's not
   on the mesh.)
2. **List every change it makes on a node**: files, services, ports, packages,
   and any UCI or firewall setting.
3. **Remove everything it added.** Ship a remove command that undoes all of it.
4. **Say what it runs on.** Haven 1 (Pi 4, OpenMANET), Haven 2 (Pi 5,
   OpenWrt/Morse image), Heltec. Gate, points, or both.
5. **Use a free port.** In use already: 80 and 443 (LuCI), 8443 (aircraft map),
   8444 (Parallel Toolchain), 8090 (Toolchain SDR agent).
6. **No secrets.** Never print, log or commit a key or password. Don't hard-code
   a node's root password; let SSH ask for it.
7. **Make the installer safe to run again.** A factory reset or a firmware update
   that starts fresh deletes extension files, so people will run it again.

## Make one

1. Copy [`_template/`](_template/) to `extensions/<your-extension>/`. Use a
   short lowercase name with hyphens.
2. Fill in its README. Delete the parts that don't apply.
3. Replace the example in `install.sh` with what your extension installs.
4. Test install and remove on a real mesh: at least one gate and one point.
   Check `batctl n` on both before and after.
5. Open a pull request that adds your folder and a row to the table above.
