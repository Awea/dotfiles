<p align="center">
  <img src="documentation-images/README-header.gif" alt="">
</p>
<p align="center">
  This is <strong>my local configuration</strong>.
</p>

- - -

## 📝 Table of contents
- [**Prerequisites**](#prerequisites)
- [**Commands**](#commands)
- [**Software manual configuration**](#software-manual-configuration)
  - [**Fonts**](#fonts)
  - [**Sublime Text**](#sublime-text)
  - [**Brave**](#brave)
  - [**Google Chrome**](#google-chrome)
  - [**Thunderbird**](#thunderbird)
- [**License**](#license)

- - -

<a name="prerequisites"></a>
## ⚙️ Prerequisites
- [**asdf**](https://github.com/asdf-vm/asdf)
- [**Antibody**](https://getantibody.github.io/)

<a name="commands"></a>
## ⌨️ Commands
### Install
```makefile
## Create symbolic links for files/folders with a .symlink suffix

make links
```

💡 Symbolic links are created between `$PWD/[file-or-folder].symlink` and `$HOME/.[file-or-folder]`.

### Help
```makefile
## List available commands

make help
```

<a name="software-manual-configuration"></a>
## 🔧 Software manual configuration

<a name="fonts"></a>
### Fonts
The monospace font I use for coding is [**Cascadia Code**](https://github.com/microsoft/cascadia-code).

<a name="sublime-text"></a>
### Sublime Text
Install [**Package Control**](https://packagecontrol.io/installation)

<a name="brave"></a>
### Brave
On Linux, `scripts/programs/brave` installs Brave, sets it as the default browser and turns
off Rewards, Brave Wallet, the VPN, Leo AI, News and Talk. `brave://policy` shows these
policies. On macOS, the Brewfile installs Brave. Then:
1. Set Brave as the default browser in System Settings > Desktop & Dock.
2. In `brave://settings/web3`, set the default Ethereum and Solana wallet to "Extensions (no fallback)".
3. In `brave://settings/leo-ai`, turn off Leo in the sidebar, the right-click menu and the address bar.
4. In `brave://settings/appearance`, hide the Rewards, Wallet, VPN and Leo AI buttons.
5. In the settings of the new tab page, turn off News and Talk.

Move the data from Firefox (do it once):
1. Close Firefox.
2. In Brave, open `brave://settings/importData`.
3. Select Mozilla Firefox. When the list shows more than one Firefox profile, select `default-release`.
4. Select bookmarks and history, then import.
5. Install the add-ons again from the Chrome Web Store.

Move the passwords with a CSV file. The direct import from Firefox keeps only the logins with no username:
1. In Firefox, open `about:logins`. In the ⋯ menu, select "Export passwords". Save the file in your home folder, not in Dropbox.
2. In Brave, open `brave://password-manager/settings` and select "Import passwords".
3. Select the CSV file and read the result.
4. Delete the CSV file with `shred -u <file>`. It holds all the passwords in plain text.

Sync with Android:
1. In Brave on the laptop, open `brave://settings/braveSync/setup`, start a new sync chain and select Phone/Tablet. Brave shows a QR code.
2. On the laptop, turn on the sync of bookmarks, passwords, history and open tabs.
3. Install Brave on Android from the Play Store.
4. On Android, open Settings > Sync > Scan or enter sync code, and scan the QR code.
5. On Android, in Settings > Sync > Manage your synced data, turn on bookmarks, passwords, history and open tabs. Each device keeps its own list of data to sync.

💡 For a chain that exists, `brave://settings/braveSync/setup` shows the QR code under Add new device > Phone/Tablet.

💡 Keep the sync code in a safe place. A new device needs the code or a device that is already in
the chain.

In DevTools, disable the cache while DevTools is open

<a name="google-chrome"></a>
### Google Chrome
Disable Chrome cache while DevTools is open

<a name="thunderbird"></a>
### Thunderbird
Set a [mail signature](https://github.com/wearemd/mail-signatures) for each account

<a name="license"></a>
## 📄 License
**My dotfiles** are licensed under the [GNU General Public License v3.0](LICENSE).
