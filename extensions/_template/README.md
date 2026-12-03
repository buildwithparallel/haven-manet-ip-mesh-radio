# My Extension

<!--
Template for a Haven extension. Copy this folder to extensions/<your-extension>/,
then fill in each section and delete the ones that don't apply. Delete this
comment too. See ../README.md for the rules an extension follows.

As shipped, install.sh puts a small read-only command on every node, so you can
try the install and remove flow before writing your own.
-->

One sentence: what this adds to a Haven mesh, and who it's for.

| | |
|---|---|
| **Runs on** | Gate, points, or both · Haven 1 / Haven 2 / Heltec |
| **Needs** | Packages or hardware it needs, for example an RTL-SDR or `python3`. "Nothing extra" if so. |
| **Changes on each node** | `/usr/bin/my-extension`. List every file, service, port, package and UCI or firewall setting. |
| **Port** | The port it listens on, or "none" |
| **Status** | Experimental, or tested on a real mesh (say which hardware) |
| **Maintainer** | Your name or GitHub handle |

## What it does

A few sentences or a short list. A screenshot helps if it has a page.

## Install

From a computer that can SSH to the gate:

```sh
cd extensions/my-extension
./install.sh root@<gate address> <point mesh IP> <point mesh IP> ...
```

Points are reached through the gate. Each node asks for its root password unless
you use SSH keys.

## Use

How to run it or where to open it, for example `https://<node address>:<port>`.
The example command prints the node's name, mesh address and how many BATMAN-adv
neighbors it hears:

```sh
my-extension
```

## Remove

```sh
./install.sh --remove root@<gate address> <point mesh IP> ...
```

## Limits

What it doesn't do, what can go wrong, and anything a factory reset or firmware
update removes.

## Files

| Path | Role |
|---|---|
| `install.sh` | Installs on the gate and points; `--remove` undoes it |
| `files/my-extension.sh` | The command copied to `/usr/bin/my-extension` on each node |
