# Sasa

A local-first day organiser. It reads the calendars and tasks you already keep in a CalDAV server (such as Radicale, directly or through DAVx⁵ on Android) and helps you use your free time: a morning brief, "I'm free, what now?" suggestions, and more. It is not meant to become another calendar.

## Install

Download the files from the [latest release](https://github.com/dkgmgo/sasa/releases/latest).

### Android

1. Download `sasa-<version>.apk` on the phone and open it.
2. To get updates, install the new APK over the old one (your settings are kept), or let [Obtainium](https://github.com/ImranR98/Obtainium) watch this repository's releases.

### Linux (x86_64)

Needs GTK 3, libsecret and a running keyring (GNOME Keyring or KWallet), which most desktops already have. Install `secret-tool` too (`libsecret-tools` on Debian/Ubuntu, `libsecret` on Fedora) so the
background jobs can read your CalDAV password from the keyring.

```bash
tar xzf sasa-<version>-linux-x86_64.tar.gz
cd sasa-<version>-linux-x86_64
./install.sh
```

This puts the app in `~/.local/share/sasa/app`, adds Sasa to your app menu, and installs the `sasa`command-line tool to `~/.local/bin/sasa` (set `PREFIX` to use another place than `~/.local`). To update, run the new version's `install.sh`. `./install.sh --uninstall` removes the app, the command and the timers, and keeps your data.

## Setup

### 1. A synced folder

Sasa keeps its own data (settings, history, weekly reports) as plain files in a `Sasa/` folder inside a folder you choose. To share it between your phone and your computer, pick a folder that a sync app already keeps in step on both, for example with [Syncthing](https://syncthing.net/) (on Android: [Syncthing-Fork](https://f-droid.org/fr/packages/com.github.catfriend1.syncthingfork/)):

1. Create a folder on the computer, e.g. `~/Sync`, and share it in Syncthing with the phone.
2. Accept it on the phone, e.g. as `/storage/emulated/0/Sync`.
3. On first start, Sasa asks for this folder on each device: choose the same shared folder. On Android this opens the system folder picker; Sasa keeps access to that folder only.

Each device writes only to its own files, so the sync app never has two devices editing the same file. If the sync app still makes conflict copies of `config.json`, Sasa shows a banner. Passwords and API keys are never written to this folder.

### 2. Calendars and tasks

Sasa reads your calendars and tasks and never changes them. Choose the source in the setup screen (later: Settings -> Folder and account).

**CalDAV server (Linux, or Android without DAVx⁵).** 
1. Choose **CalDAV server**, enter the server URL your user name and password, and press **Test connection**.
2. The password is kept in the system keyring (Linux) or Android's encrypted storage.

**Android with DAVx⁵ (recommended on the phone).**
1. Install [DAVx⁵](https://www.davx5.com/) and add your CalDAV account (e.g. your Radicale URL).
2. In DAVx⁵, turn on sync for the calendars you want. For tasks, install [Tasks.org](https://tasks.org/) (or OpenTasks) and turn on sync for your task lists.
3. In Sasa choose **DAVx⁵ on this phone** and allow access to calendars and tasks.

Sasa then reads what DAVx⁵ already synced, with no network access of its own. You can also enter your CalDAV account in the same screen (optional).

### 3. Background jobs on Linux (systemd timers)

The morning brief, nudges and the weekly report run from the `sasa` command, so the app window does not have to stay open. After choosing your folder in the app:

```bash
~/.local/bin/sasa install-timers
systemctl --user daemon-reload
systemctl --user enable --now sasa-brief.timer sasa-tick.timer
systemctl --user list-timers 'sasa-*' # check
~/.local/bin/sasa status # folder, device, CalDAV account
```

`sasa-brief.timer` sends the brief at the time set in the app; `sasa-tick.timer` runs every 15 minutes for nudges and the weekly report, and moves the brief timer when you change the brief time. The command uses the same folder and keyring entry as the app. See
[apps/cli/README.md](apps/cli/README.md) for options and other ways to give it the password.

### 4. Notifications and battery on Android

Sasa runs a background check about once an hour to refresh the brief, send nudges and write the weekly report. Android may delay or skip it to save battery, so:

- Allow notifications when Sasa asks.
- Allow **exact alarms** (Android 12+) so the brief arrives on time: Settings in Sasa shows a button for it when it is missing.
- Set battery use to **Unrestricted**: Otherwise nudges can be late by hours, or stop until you open the app.

Opening the app always refreshes everything, so the brief is at most about an hour old.

## Development

Requirements: Flutter (stable), Android SDK with JDK 21, Linux desktop build
tools (clang, cmake, ninja, GTK 3 and libsecret headers: `libsecret-1-dev` on Debian/Ubuntu, `libsecret-devel` on Fedora), podman and podman-compose.

```bash
flutter pub get
tools/check.sh # format, analyze, all tests
(cd apps/app && flutter run -d linux)
(cd apps/app && flutter run -d android)
dart run sasa_cli:sasa --help
tools/radicale-test/up.sh # test CalDAV server on 127.0.0.1:5232
(cd packages/caldav && dart test -P integration) # needs the test server
```

## Data

- Your calendars and tasks stay where they are; Sasa only reads them.
- Sasa's own data (settings shared between devices, event logs, reports) goes in a `Sasa/` folder inside a folder you already sync (Syncthing or Nextcloud). Each device appends only to its own `Sasa/devices/<device-id>/log-YYYY-MM.jsonl`.
- Passwords never go in the synced folder.

See [How suggestions are picked](packages/core/README.md#how-suggestions-are-picked) for the rules behind "I'm free" and `sasa suggest`.

## Disclaimer

This app has been coded with the help of AI tools and I had no prior knowledge on Flutter and Dart
