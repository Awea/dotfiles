{ config, pkgs, lib, inputs, ... }:

let
  inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux system;
in
{
  home.username = "awea";
  home.homeDirectory = if isDarwin then "/Users/awea" else "/home/awea";

  # Do NOT change after the first install.
  # https://nix-community.github.io/home-manager/options.xhtml#opt-home.stateVersion
  home.stateVersion = "25.11";

  # Let home-manager manage itself.
  programs.home-manager.enable = true;

  # Pin `nixpkgs#...` (as in `nix run nixpkgs#forgejo-mcp`) to the rev of
  # flake.lock. The global registry points to the unstable channel: after the
  # 1 h tarball TTL, a channel update makes nix fetch and evaluate nixpkgs again
  # (about 30 s), and an MCP server start goes past the 30 s Claude Code limit.
  nix.registry.nixpkgs.flake = inputs.nixpkgs;

  # Remove the unused store paths every week, whatever the free space is. For
  # example, a flake evaluation copies each worktree to the store, and these
  # copies stay after the worktree goes. A systemd user timer (Linux) or a
  # launchd agent (macOS) runs it. The old generations stay: prune-disk removes
  # them when / is low. No options: the launchd agent gives nix.gc.options as
  # one argument, so "--delete-older-than 14d" fails there.
  nix.gc = {
    automatic = true;
    dates = "weekly";
    randomizedDelaySec = "1h";
  };

  # Packages installed here land on $PATH everywhere (via ~/.nix-profile/bin).
  home.packages = with pkgs; [
    ripgrep
    fd
    jq
    uv
    # The Alloy of the Claude usage of the vault leader (system/claude-usage).
    grafana-alloy
    codex
    # Apt has tmux 3.2a, too old for OSC 8 hyperlinks (tmux 3.4+).
    tmux
    # Apt has mosh 1.3.2, which drops OSC 52: a copy in a remote tmux does
    # not reach the local clipboard. mosh 1.4 passes it.
    # Nix mosh runs the Nix ssh, which has no GSSAPI and no Apple options: it
    # warns on the GSSAPI line of /etc/ssh/ssh_config, and fails on an Apple
    # option such as UseKeychain. --ssh=ssh runs the ssh of $PATH, the one
    # that a plain `ssh` runs. A later --ssh on the command line wins.
    (symlinkJoin {
      name = "mosh-system-ssh";
      paths = [ mosh ];
      nativeBuildInputs = [ makeWrapper ];
      postBuild = ''
        wrapProgram $out/bin/mosh --add-flags --ssh=ssh
      '';
    })
    # The editor of the Renux file peek (renux/look.sh): keys as in Sublime
    # Text and VS Code, a file tree and a ctrl+p file finder. Config in
    # config/fresh.
    fresh-editor
    # The markdown view of the Renux file peek (bin.symlink/renux-open): Leaf, the
    # release pinned in leaf.nix. A drag selects text and copies it without the
    # wrap, and @ asks an agent pane about the selection. Config in config/leaf.
    (callPackage ./leaf.nix { })
    # Renux, the Rex client, with the patches of renux/patches (renux.nix). On the Mac,
    # Renux.app goes to ~/Applications/Home Manager Apps, so Spotlight finds it.
    inputs.self.packages.${system}.renux
    # The picture view of the Renux file peek (bin.symlink/picture-view): python3 with
    # Pillow and pillow-heif (.heic photos), and mcat to render an svg, or a mermaid
    # diagram when mermaid-cli is not here.
    (writeShellScriptBin "picture-view-python" ''
      exec ${python3.withPackages (ps: [ ps.pillow ps.pillow-heif ])}/bin/python3 "$@"
    '')
    mcat
    # The use flake of direnv: config/direnv/direnvrc sources its direnvrc from
    # ~/.nix-profile. direnv itself comes from apt or brew.
    nix-direnv
  ]
  # mermaid-cli renders a .mmd for picture-view at scale 3. It brings chromium (about
  # 2.3 GB), so only on Linux: macOS uses the mcat render (1x).
  ++ lib.optionals isLinux [ mermaid-cli ];

  # Nix programs find the GPU drivers in /run/opengl-driver, as on NixOS.
  # scripts/programs/nix-home-manager runs the root setup that makes the link.
  # The version must be the version of the host driver (nvidia-smi). After an apt
  # update of the driver, set the new version and the hash that this prints:
  #   nix store prefetch-file https://download.nvidia.com/XFree86/Linux-x86_64/<version>/NVIDIA-Linux-x86_64-<version>.run
  targets.genericLinux.gpu = lib.mkIf isLinux {
    enable = true;
    # The NVIDIA driver is unfree: allow it, and only it. The host already runs
    # this driver from apt, under the same NVIDIA license.
    packages = import inputs.nixpkgs {
      inherit system;
      config = {
        allowUnfreePredicate = p: lib.getName p == "nvidia-x11";
        nvidia.acceptLicense = true;
      };
    };
    nvidia = {
      enable = true;
      version = "580.178.04";
      sha256 = "sha256-WXWobuRb/8tib1GuM9EWmxCBhqLqR61lHnLxP6S21vk=";
    };
  };

  # macOS has no systemd: these services are Linux only.
  systemd.user = lib.mkIf isLinux {
    # Start/restart changed systemd user services automatically on `switch`.
    startServices = "sd-switch";

    # The switch asks `systemctl --user is-system-running` before sd-switch. The Nix
    # systemctl talks only to $XDG_RUNTIME_DIR/systemd/private and does not fall back
    # to the user D-Bus. When that socket refuses it, the switch writes "User systemd
    # daemon not running" and starts no unit. The systemctl of the host matches the
    # running user systemd and falls back to D-Bus.
    systemctlPath = "/usr/bin/systemctl";

    # Free disk space every day, only when / has less than 100G free.
    # The script lives in the dotfiles: bin.symlink/prune-disk.
    services.prune-disk = {
      Unit.Description = "Free disk space when / is low";
      Service = {
        Type = "oneshot";
        ExecStart = "%h/.bin/prune-disk";
        Nice = 19;
        IOSchedulingClass = "idle";
      };
    };

    timers.prune-disk = {
      Unit.Description = "Daily disk space check";
      Timer = {
        OnCalendar = "daily";
        Persistent = true;
        RandomizedDelaySec = "1h";
      };
      Install.WantedBy = [ "timers.target" ];
    };

    # Every 10 minutes, for a worker that went away with no `dispatch.sh close`:
    # rex-job --sweep closes the ended jobs that no live Renux block uses, and
    # dispatch.sh sweep stops the dev servers of a worktree with no worker, removes the
    # worker files of the board state after 30 days, and tells the orchestrator when the
    # swap or the RAM is low. A sweep costs about 0.6 s of CPU, so
    # not more often. The "-" lets the second command run when the first fails.
    services.rex-job-sweep = {
      Unit.Description = "Sweep the ended rex-job tabs and the worktrees with no worker";
      Service = {
        Type = "oneshot";
        ExecStart = [
          "-%h/.bin/rex-job --sweep"
          "%h/.claude/skills/board-orchestrator/dispatch.sh sweep"
        ];
        Nice = 19;
      };
    };

    timers.rex-job-sweep = {
      Unit.Description = "Sweep the board every 10 minutes";
      Timer = {
        OnBootSec = "10min";
        OnUnitActiveSec = "10min";
      };
      Install.WantedBy = [ "timers.target" ];
    };

    # Forward the socket of the Mac Rex server to %t/rex-mac.sock, over SSH and ZeroTier:
    # Renux and `rex hosts` reach the host mac there, and the Mac opens no Rex port.
    # mac is a Host of ~/.ssh/config, which is not in the dotfiles. BatchMode: a service
    # cannot answer an SSH prompt. ServerAlive ends ssh 30 s after the link goes down, and
    # the restart connects again when the Mac comes back.
    services.rex-mac-forward = {
      Unit.Description = "Forward the Rex server socket of the Mac";
      Service = {
        ExecStart = ''/usr/bin/ssh -N -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=10 -o ServerAliveCountMax=3 -o ExitOnForwardFailure=yes -o StreamLocalBindUnlink=yes -L "%t/rex-mac.sock:/Users/awea/Library/Application Support/rex/server.sock" mac'';
        Restart = "always";
        RestartSec = 15;
      };
      Install.WantedBy = [ "default.target" ];
    };
  };

  # The Rex server (the unit rex.service of the apt package) logs 4 INFO lines to the
  # journal for each rex command: about 1 GB a day. This drop-in keeps only the warnings
  # and the errors. It is a drop-in and not systemd.user.services.rex: sd-switch then
  # does not restart the server on a switch, which would end each Rex session. sd-switch
  # also does no daemon-reload for a drop-in. The new level starts after
  # `systemctl --user daemon-reload && systemctl --user restart rex.service`, and the
  # restart ends each Rex session. After a Rex upgrade, compare this ExecStart with the
  # ExecStart of /usr/lib/systemd/user/rex.service: this line hides a change there.
  xdg.configFile."systemd/user/rex.service.d/log-level.conf" = lib.mkIf isLinux {
    text = ''
      [Service]
      ExecStart=
      ExecStart=/usr/bin/rex server run --log-format text --log-level warn
    '';
  };

  # macOS does not read the phone inbox of the board orchestrator: the vault syncs to each
  # computer, and the Linux host reads it. With two readers, a note got two cards and two
  # replies. See inbox_host in claude/skills/board-orchestrator/lib.sh.
  xdg.configFile."board-orchestrator/no-inbox" = lib.mkIf isDarwin { text = ""; };

  # macOS: the same job as a launchd user agent (~/Library/LaunchAgents).
  # Logs go to ~/Library/Logs, there is no journal.
  launchd.agents = lib.mkIf isDarwin {
    # Same schedule as the systemd timer: daily at midnight. launchd runs a
    # missed run on wake, like Persistent=true. Nice + LowPriorityIO match
    # Nice=19 and IOSchedulingClass=idle.
    prune-disk = {
      enable = true;
      config = {
        ProgramArguments = [ "${config.home.homeDirectory}/.bin/prune-disk" ];
        StartCalendarInterval = [ { Hour = 0; Minute = 0; } ];
        ProcessType = "Background";
        Nice = 19;
        LowPriorityIO = true;
        StandardOutPath = "${config.home.homeDirectory}/Library/Logs/prune-disk.log";
        StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/prune-disk.log";
      };
    };

    # Same job as the systemd timer rex-job-sweep. launchd gives a short PATH: add the
    # folders of rex (~/.local/bin, the link to the rex of Rex.app that
    # scripts/programs/rex makes), of Nix (jq) and of Homebrew.
    rex-job-sweep = {
      enable = true;
      config = {
        ProgramArguments = [
          "/bin/sh"
          "-c"
          ''"$HOME/.bin/rex-job" --sweep; exec "$HOME/.claude/skills/board-orchestrator/dispatch.sh" sweep''
        ];
        StartInterval = 600;
        ProcessType = "Background";
        Nice = 19;
        EnvironmentVariables.PATH = lib.concatStringsSep ":" [
          "${config.home.homeDirectory}/.local/bin"
          "${config.home.homeDirectory}/.nix-profile/bin"
          "/nix/var/nix/profiles/default/bin"
          "/opt/homebrew/bin"
          "/usr/local/bin"
          "/usr/bin"
          "/bin"
        ];
        StandardOutPath = "${config.home.homeDirectory}/Library/Logs/rex-job-sweep.log";
        StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/rex-job-sweep.log";
      };
    };

    # The nix.gc agent above has no log: add one. The Nix daemon does the gc
    # work, so Nice and LowPriorityIO do not help here.
    nix-gc.config = {
      ProcessType = "Background";
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/nix-gc.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/nix-gc.log";
    };
  };
}
