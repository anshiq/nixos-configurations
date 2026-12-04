# /etc/nixos/home.nix
{
  config,
  lib,
  pkgs,
  ...
}:

let
  themes = import ./themes;
  themeGen = import ./themes/generators.nix { inherit lib; };
  # Static fallback for zellij (settings.theme and the `zellij` function).
  schedule = import ./themes/schedule.nix;
  fallbackTheme = (builtins.head schedule).theme;

  # ---- Zellij: keybinding help (Alt / tooltip, Alt k cheatsheet) and bar hint ----
  # The keybinds in programs.zellij below replace all of zellij's defaults,
  # so this cheatsheet is the only list of them. Keep it in step with them.
  zellijHelp = pkgs.writeText "zellij-keys.txt" ''
    ZELLIJ KEYBINDINGS            (q closes this, arrows / j k scroll)
    =====================================================================

    Mouse
      Click a tab in the bar           switch to it
      Click / drag / scroll in panes   focus, select (copies), scroll

    Anywhere
      Alt /               tooltip: keys of this mode (see bar)
      Alt k               this full help (keys)

    Normal mode
      Alt t               new tab
      Alt w               close the current tab
      Alt ,   Alt .       previous / next tab
      Ctrl n              new pane
      Ctrl h j k l        move focus left / down / up / right
      Ctrl f              show / hide floating panes
      Alt -   Alt =       shrink / grow the pane
      Ctrl g              lock / unlock (keys go to the program)
      Ctrl p/t/s/o        pane / tab / scroll / session mode (Esc leaves)

    Pane mode (Ctrl p)
      n new   x close   f fullscreen   z toggle frames   r rename
      h j k l move focus

    Tab mode (Ctrl t)
      n new   x close   r rename   h / l previous / next   1-4 go to tab

    Scroll mode (Ctrl s)
      j / k line   d / u half page   G bottom   / search (then n / N)

    Session mode (Ctrl o)
      d detach   w session manager   c configuration
  '';

  # One-row bar: zellij's compact-bar with its built-in "Alt / Tooltip" hint at
  # the right. The tooltip key must also be bound (see keybinds below); it
  # pops up the keys available in the current mode.
  zellijBar = ''
    pane size=1 borderless=true {
        plugin location="zellij:compact-bar" {
            tooltip "Alt /"
        }
    }
  '';
in
{
  imports = [
    ./desktop/home.nix
    ./desktop/settings-app.nix
    ./desktop/greeter-sync.nix
    ./ytermusic.nix
    ./ai/mcp.nix # one MCP server list for Claude Code, Codex, opencode
    ./ai/craft # ArtCraft apps: GUIs, CLIs, *-live launchers (versions in ai/craft/apps.nix)
    ./ai/claude # personal Claude Code skills, live-linked into ~/.claude/skills
  ];

  home.stateVersion = "26.05";

  home.username = "nixos";
  home.homeDirectory = "/home/nixos";

  # LSPs/formatters helix/languages.toml references (helix itself comes from
  # programs.helix below)
  home.packages = with pkgs; [
    ngrok

    # Disk usage visualizer (treemap)
    qdirstat

    # LSPs
    typescript-language-server
    vscode-langservers-extracted # eslint, html, css, json servers
    tailwindcss-language-server
    yaml-language-server
    marksman
    taplo
    rust-analyzer
    gopls
    clang-tools # clangd
    jdt-language-server
    python3Packages.python-lsp-server
    python3Packages.flake8
    bash-language-server
    kotlin-language-server
    nixd

    # Formatters
    prettier
    black
    gotools # goimports
    nixfmt # nix formatter (nixfmt-rfc-style is the same package, deprecated name)
    shfmt

    # Used in your keybinds
    lazygit
    # Terminal markdown viewer (`mdt FILE`): scrollable, wraps to the terminal
    # width. Replaced glow, whose output was clipped/raw in some terminals.
    md-tui

    #git
    git-filter-repo

    ############################
    ## Dev Toolchains
    ############################

    # C / C++
    gcc # includes g++ (gcc wrapper handles both)
    # clang: Odin links via `clang`. Both cc-wrappers ship cc/c++/ld/binutils
    # and already default to meta.priority 10 (so lib.lowPrio ties), so push
    # clang to 20: gcc keeps the shared names, clang only adds clang/clang++.
    (lib.setPrio 20 clang)
    gnumake
    cmake
    pkg-config # almost always needed alongside cmake/gcc for library detection

    # Java
    jdk21 # pin a specific LTS version rather than floating `jdk`

    # Android (FlorisBoard needs compileSdk 36 / NDK 29.0.14206865 - see
    # ~/myprojects/mykeyboard/gradle.properties and gradle/tools.versions.toml).
    # android-tools (below) provides adb/fastboot without any SDK. A full
    # SDK/NDK lives under ~/Android/Sdk (a writable dir, unlike a
    # nix-store-provided SDK would be); install it by unzipping
    # cmdline-tools there and running sdkmanager. ANDROID_HOME/PATH below
    # just point the shell at that directory so adb/sdkmanager/etc. work
    # from the CLI too. Prebuilt SDK binaries (aapt2, emulator, NDK
    # toolchain) are unpatched non-Nix ELF binaries; programs.nix-ld
    # (configuration.nix) is what lets them actually run on NixOS.
    android-tools # adb, fastboot, mkbootimg, e2fsdroid, avbtool, etc.

    # Video tutorial pipeline (~/nodejs-tutorial-video)
    ffmpeg # encode / composite / mux
    vhs # scripted terminal recordings (.tape -> mp4); bundles ttyd
    piper-tts # local neural text-to-speech for voiceover

    # Node.js
    nodejs_22 # pin a version instead of floating `nodejs`

    # Go
    go

    # Rust
    rustc
    cargo
    rustfmt
    clippy
    # rust-analyzer already listed above under LSPs - not duplicated

    # Python
    python3
    python3Packages.pip
    python3Packages.virtualenv
    uv

    ############################
    ## Bun (installed via home.packages; BUN_INSTALL env var set below)
    ############################
    bun

    ## DB's
    postgresql

    # awscli
    awscli2

    # Infrastructure as code. Terraform is BSL-licensed (unfree in nixpkgs;
    # nixpkgs.config.allowUnfree is on in configuration.nix).
    terraform

    ueberzugpp
    hugo
  ];

  # Package only; config.toml/languages.toml are live links into the checkout
  # (edits - including `:config-open` in Helix - land in ./helix/ and apply on
  # `:config-reload`, no rebuild). The theme file is a symlink theme-switch
  # flips (helix/themes/current.toml).
  programs.helix.enable = true;
  xdg.configFile."helix/config.toml".source =
    config.lib.file.mkOutOfStoreSymlink /etc/nixos/helix/config.toml;
  xdg.configFile."helix/languages.toml".source =
    config.lib.file.mkOutOfStoreSymlink /etc/nixos/helix/languages.toml;

  xdg.configFile."opencode/AGENTS.md".source =
    config.lib.file.mkOutOfStoreSymlink /etc/nixos/.claude/CLAUDE.md;
  home.file.".claude/CLAUDE.md".source =
    config.lib.file.mkOutOfStoreSymlink /etc/nixos/.claude/CLAUDE.md;

  ############################################################
  ## Fish shell
  ############################################################
  # Migrated from config.fish. What moved where:
  #  - PATH additions      -> home.sessionPath (idiomatic, shell-agnostic)
  #  - BUN_INSTALL / GOPATH -> home.sessionVariables
  #  - aliases             -> programs.fish.shellAliases
  #  - functions (mkcd, gfile, y, dev) -> programs.fish.functions
  #  - zoxide integration  -> programs.zoxide in configuration.nix
  #  - fzf integration     -> programs.fzf.enableFishIntegration (below),
  #    which generates the exact same `fzf --fish | source` for you.

  home.sessionVariables = {
    BUN_INSTALL = "$HOME/.bun";
    GOPATH = "$HOME/.go";
    # GOROOT = "${pkgs.go}/share/go";
    GOTOOLCHAIN = "auto";

    JAVA_HOME = "${pkgs.jdk21}/lib/openjdk";
    NPM_CONFIG_PREFIX = "$HOME/.npm-global";

    # Shared SDK install location (Android Studio's old default). Point CLI tooling
    # (gradlew, adb, sdkmanager) at the same place Studio's SDK Manager
    # installs/updates things, so there's only one SDK on disk.
    ANDROID_HOME = "$HOME/Android/Sdk";
    ANDROID_SDK_ROOT = "$HOME/Android/Sdk"; # deprecated alias some tools/scripts still read

    # FlorisBoard's lib/native pins this NDK version in
    # gradle/tools.versions.toml; some non-Gradle tooling (clangd, manual
    # ndk-build) looks for ANDROID_NDK_HOME/ROOT instead of reading that file.
    ANDROID_NDK_HOME = "$HOME/Android/Sdk/ndk/29.0.14206865";
    ANDROID_NDK_ROOT = "$HOME/Android/Sdk/ndk/29.0.14206865";

    # avdmanager writes AVDs under XDG_CONFIG_HOME (~/.config/.android/avd)
    # on this system, but the `emulator` binary's own default search path is
    # $ANDROID_SDK_HOME/avd or ~/.android/avd - it never looks at
    # XDG_CONFIG_HOME. Without this it fails with "Unknown AVD name" even
    # though `avdmanager list avd` shows the AVD just fine.
    ANDROID_AVD_HOME = "$HOME/.config/.android/avd";

    # Rust doesn't need CARGO_HOME/RUSTUP_HOME unless you use rustup
    # (you're using pkgs.rustc/cargo directly, so this is optional) - but
    # lib/native/src/main/rust/CMakeLists.txt specifically find_program()s
    # `rustup` (installed via rustup.rs into ~/.cargo/bin, not from nixpkgs -
    # nixpkgs' rustc/cargo below don't provide the `rustup target add`
    # cross-compilation workflow that build needs) to add the Android
    # targets and build the native lib, so CARGO_HOME must stay the rustup
    # default here.
    CARGO_HOME = "$HOME/.cargo";
  };

  home.sessionPath = [
    "$HOME/.npm-global/bin"
    "$HOME/.local/bin"

    "$HOME/.go/bin"

    # Android SDK CLI tools (installed manually into $ANDROID_HOME - unzip
    # cmdline-tools and run its bin/sdkmanager). cmdline-tools/latest is
    # where `sdkmanager`/`avdmanager` end up.
    "$HOME/Android/Sdk/platform-tools" # adb, fastboot
    "$HOME/Android/Sdk/emulator"
    "$HOME/Android/Sdk/cmdline-tools/latest/bin" # sdkmanager, avdmanager
    "$HOME/Android/Sdk/build-tools/36.0.0" # aapt2, zipalign, apksigner (matches gradle/tools.versions.toml)
    "$HOME/Android/Sdk/cmake/4.1.2/bin" # cmake, ninja (matches gradle/tools.versions.toml)

    # rustup shims (rustup.rs install, not nixpkgs) - lib/native's CMake
    # build needs the real `rustup` binary here; keeping it on PATH too so
    # `cargo`/`rustc`/`rustup target add` work interactively for this project.
    "$HOME/.cargo/bin"
  ];

  programs.fish = {
    enable = true;

    shellAliases = {
      glog = "git log --oneline --graph --decorate";
      reload = "source ~/.config/fish/config.fish";
      zjl = "zellij list-sessions";
      zja = "zellij attach";
    };

    interactiveShellInit = ''
      if type -q hx
          set -gx EDITOR hx
      else if type -q nvim
          set -gx EDITOR nvim
      else if type -q vi
          set -gx EDITOR vi
      end


      set -gx VISUAL $EDITOR
    '';

    functions = {
      mkcd = {
        description = "Create a directory and cd into it";
        body = ''
          if test (count $argv) -eq 0
              echo "Usage: mkcd <dir>"
              return 1
          end
          mkdir -p $argv[1]; and cd $argv[1]
        '';
      };

      gfile = {
        description = "Create one or more files along with parent directories";
        body = ''
          if test (count $argv) -eq 0
              echo "Usage: gfile ./path/to/file1.ext ./another/file2.ts ..."
              return 1
          end
          for filepath in $argv
              set dir (dirname $filepath)
              mkdir -p $dir
              if not test -e $filepath
                  touch $filepath
                  echo "Created: $filepath"
              else
                  echo "Already exists: $filepath"
              end
          end
        '';
      };

      igrep = {
        description = "grep -r that ignores common junk dirs (.git, .m2, node_modules, etc) by default";
        body = ''
          grep --color=auto -r \
              --exclude-dir=.git \
              --exclude-dir=.m2 \
              --exclude-dir=.gradle \
              --exclude-dir=node_modules \
              --exclude-dir=.venv \
              --exclude-dir=venv \
              --exclude-dir=__pycache__ \
              --exclude-dir=dist \
              --exclude-dir=build \
              --exclude-dir=target \
              --exclude-dir=.next \
              --exclude-dir=.idea \
              --exclude-dir=vendor \
              $argv
        '';
      };

      ifind = {
        description = "find that prunes common junk dirs (.git, .m2, node_modules, etc) by default";
        body = ''
          set -l dir "."
          if test (count $argv) -gt 0; and not string match -q -- "-*" $argv[1]
              set dir $argv[1]
              set -e argv[1]
          end

          find $dir \( \
              -name .git -o \
              -name .m2 -o \
              -name .gradle -o \
              -name node_modules -o \
              -name .venv -o \
              -name venv -o \
              -name __pycache__ -o \
              -name dist -o \
              -name build -o \
              -name target -o \
              -name .next -o \
              -name .idea -o \
              -name vendor \
          \) -prune -o $argv -print
        '';
      };

      irg = {
        description = "ripgrep that ignores common junk dirs (.m2, node_modules, etc) even when not gitignored";
        body = ''
          rg --glob='!.git' \
              --glob='!.m2' \
              --glob='!.gradle' \
              --glob='!node_modules' \
              --glob='!.venv' \
              --glob='!venv' \
              --glob='!__pycache__' \
              --glob='!dist' \
              --glob='!build' \
              --glob='!target' \
              --glob='!.next' \
              --glob='!.idea' \
              --glob='!vendor' \
              $argv
        '';
      };

      ifd = {
        description = "fd that ignores common junk dirs (.m2, node_modules, etc) even when not gitignored";
        body = ''
          fd --exclude=.git \
              --exclude=.m2 \
              --exclude=.gradle \
              --exclude=node_modules \
              --exclude=.venv \
              --exclude=venv \
              --exclude=__pycache__ \
              --exclude=dist \
              --exclude=build \
              --exclude=target \
              --exclude=.next \
              --exclude=.idea \
              --exclude=vendor \
              $argv
        '';
      };

      itree = {
        description = "tree that ignores common junk dirs (.git, .m2, node_modules, etc) by default";
        body = ''
          tree -I '.git|.m2|.gradle|node_modules|.venv|venv|__pycache__|dist|build|target|.next|.idea|vendor' $argv
        '';
      };

      y = {
        description = "Open yazi and cd into last directory on exit";
        body = ''
          set tmp (mktemp -t "yazi-cwd.XXXXX")
          yazi $argv --cwd-file="$tmp"

          if set cwd (command cat -- "$tmp")
              and test -n "$cwd"
              and test "$cwd" != "$PWD"
              builtin cd -- "$cwd"
          end

          rm -f -- "$tmp"
        '';
      };

      dev = {
        description = "Launch Zellij with dev layout in current dir";
        body = ''
          zellij --layout ${config.xdg.configHome}/zellij/layouts/dev.kdl
        '';
      };

      zellij = {
        description = "Wraps zellij to run sessions against the live theme config";
        body = ''
          # Session history cap: keep only the 15 newest EXITED (resurrectable)
          # sessions, delete the rest. zellij has no built-in limit. Live
          # sessions are never touched (no --force, EXITED lines only).
          # `--reverse` lists newest first, so skip the first 15.
          for old in (command zellij list-sessions --no-formatting --reverse 2>/dev/null \
                  | string match -r '^\S+(?= .*\(EXITED)' | tail -n +16)
              command zellij delete-session $old >/dev/null 2>&1
          end

          # theme-switch rewrites this copy on every switch. Zellij watches its
          # active config file and re-applies theme changes live, so sessions
          # started with it recolor without a restart - unlike the stock
          # ~/.config/zellij/config.kdl, which is a read-only template with
          # every theme inlined. Fall back to the stock config only when the
          # copy is missing (first login, before theme-init has run).
          set -l live_config "$HOME/.local/state/desktop/zellij-config.kdl"
          set -l config_args
          test -f $live_config; and set config_args --config $live_config

          command zellij $config_args $argv
        '';
      };
    };
  };
  ############################################################
  ## fzf - fuzzy finder
  ############################################################
  programs.fzf = {
    enable = true;
    enableFishIntegration = true;
  };

  ############################################################
  ## direnv - per-directory env vars (looks for a `.envrc` file in the
  ## cwd or a parent dir; auto-exports its vars while you're inside that
  ## tree and unsets them on leaving; prompts once for `direnv allow`
  ## per project so nothing runs without your say-so).
  ############################################################
  programs.direnv = {
    enable = true;
    enableFishIntegration = true;
    nix-direnv.enable = true; # caches `use nix`/`use flake` evaluations
  };

  ############################################################
  ## Zellij - terminal multiplexer
  ############################################################
  # The keybinds block from config.kdl uses `clear-defaults=true` at
  # the top, which is verbatim KDL syntax rather than a structured
  # home-manager option, so it's passed through `extraConfig` unchanged
  # to guarantee byte-for-byte identical keybindings. Everything else
  # (theme, default_shell, mouse_mode, etc.) uses the structured
  # `settings` option, which is the idiomatic, type-checked path.
  programs.zellij = {
    enable = true;
    enableFishIntegration = true; # you launch zellij manually / via `dev`, not on every shell start

    settings = {
      # Fallback only: sessions started through the `zellij` fish function
      # below run against ~/.local/state/desktop/zellij-config.kdl, which
      # theme-switch rewrites on every switch (and zellij live-reapplies).
      # This default matters only for a session started some other way - it
      # is the schedule's first entry rather than a hand-picked name so it
      # can't go stale if that theme is ever removed.
      theme = fallbackTheme;
      default_shell = "fish";
      default_layout = "main";
      mouse_mode = true;
      pane_frames = false;
      mirror_session = false;
      scroll_buffer_size = 10000;
      copy_on_select = true;
      show_startup_tips = false;

      plugins = {
        about.location = "zellij:about";
        compact-bar.location = "zellij:compact-bar";
        configuration.location = "zellij:configuration";
        filepicker = {
          location = "zellij:strider";
          cwd = "/";
        };
        plugin-manager.location = "zellij:plugin-manager";
        session-manager.location = "zellij:session-manager";
        status-bar.location = "zellij:status-bar";
        strider.location = "zellij:strider";
        tab-bar.location = "zellij:tab-bar";
        welcome-screen = {
          location = "zellij:session-manager";
          welcome_screen = true;
        };
      };

      load_plugins = [ "zellij:link" ];

      # Rendered from the shared theme definitions in ./themes/ (see
      # themes/generators.nix's toZellijTheme) instead of a hand-copied
      # palette - keeps this in sync with ghostty/kitty/hyprlock/Quickshell
      # automatically, and now covers every theme (not just 2), so adding a
      # theme under ./themes/ needs no change here. zellij has no live
      # theme reload, so all themes still live in the same config.kdl; the
      # `zellij` fish function above picks which one to launch with via
      # `--theme`, reading the active theme written by theme-switch.
      themes = lib.mapAttrs (name: theme: themeGen.toZellijTheme theme) themes;

      web_client.font = "JetBrainsMono Nerd Font";
    };

    # Verbatim keybinds block from your original config.kdl, preserved
    # exactly (including `clear-defaults=true`) since this is raw KDL
    # syntax rather than something the `settings` attrset models 1:1.
    #  bind "Ctrl x" { CloseFocus; } # shit shortcout
    extraConfig = ''
      keybinds clear-defaults=true {
          normal {
              bind "Alt -" { Resize "Decrease"; }
              bind "Alt =" { Resize "Increase"; }
              bind "Ctrl f" { ToggleFloatingPanes; }
              bind "Ctrl g" { SwitchToMode "locked"; }
              bind "Ctrl h" { MoveFocus "left"; }
              bind "Ctrl j" { MoveFocus "down"; }
              bind "Ctrl k" { MoveFocus "up"; }
              bind "Ctrl l" { MoveFocus "right"; }
              bind "Ctrl n" { NewPane; }
              bind "Ctrl o" { SwitchToMode "session"; }
              bind "Ctrl p" { SwitchToMode "pane"; }
              bind "Ctrl s" { SwitchToMode "scroll"; }
              bind "Ctrl t" { SwitchToMode "tab"; }
              bind "Alt t" { NewTab; }
              bind "Alt w" { CloseTab; }
              bind "Alt ," { GoToPreviousTab; }
              bind "Alt ." { GoToNextTab; }
          }
          shared {
              bind "Alt /" { MessagePlugin "compact-bar" { name "toggle_tooltip"; }; }
              bind "Alt k" { Run "${pkgs.less}/bin/less" "-R" "${zellijHelp}" { floating true; close_on_exit true; name "Keybindings"; x "5%"; y "5%"; width "90%"; height "90%"; }; }
          }
          locked {
              bind "Ctrl g" { SwitchToMode "normal"; }
          }
          pane {
              bind "f" { ToggleFocusFullscreen; SwitchToMode "normal"; }
              bind "h" { MoveFocus "left"; SwitchToMode "normal"; }
              bind "j" { MoveFocus "down"; SwitchToMode "normal"; }
              bind "k" { MoveFocus "up"; SwitchToMode "normal"; }
              bind "l" { MoveFocus "right"; SwitchToMode "normal"; }
              bind "n" { NewPane; SwitchToMode "normal"; }
              bind "r" { SwitchToMode "renamepane"; PaneNameInput 0; }
              bind "x" { CloseFocus; SwitchToMode "normal"; }
              bind "z" { TogglePaneFrames; SwitchToMode "normal"; }
          }
          tab {
              bind "1" { GoToTab 1; SwitchToMode "normal"; }
              bind "2" { GoToTab 2; SwitchToMode "normal"; }
              bind "3" { GoToTab 3; SwitchToMode "normal"; }
              bind "4" { GoToTab 4; SwitchToMode "normal"; }
              bind "h" { GoToPreviousTab; }
              bind "l" { GoToNextTab; }
              bind "n" { NewTab; SwitchToMode "normal"; }
              bind "r" { SwitchToMode "renametab"; TabNameInput 0; }
              bind "x" { CloseTab; SwitchToMode "normal"; }
          }
          scroll {
              bind "/" { SwitchToMode "entersearch"; SearchInput 0; }
              bind "G" { ScrollToBottom; SwitchToMode "normal"; }
              bind "d" { HalfPageScrollDown; }
              bind "j" { ScrollDown; }
              bind "k" { ScrollUp; }
              bind "u" { HalfPageScrollUp; }
          }
          search {
              bind "N" { Search "up"; }
              bind "n" { Search "down"; }
          }
          session {
               bind "Ctrl o" { SwitchToMode "normal"; }
               bind "d" { Detach; }
               bind "w" { LaunchOrFocusPlugin "session-manager" { floating true; }; SwitchToMode "normal"; }
               bind "c" { LaunchOrFocusPlugin "configuration" { floating true; }; SwitchToMode "normal"; }
          }
          entersearch {
               bind "Ctrl c" "Esc" { SwitchToMode "scroll"; }
               bind "Enter" { SwitchToMode "search"; }
          }
          shared_except "normal" "locked" {
               bind "Esc" "Enter" { SwitchToMode "normal"; }
          }
      }
    '';

    # Your `dev` layout, referenced by the fish `dev` function above.
    # home-manager writes this to $XDG_CONFIG_HOME/zellij/layouts/dev.kdl
    layouts = {
      # Default layout (default_layout above): zellij's compact layout plus
      # the "Alt / Tooltip" hint in the bar.
      main = ''
        layout {
            default_tab_template {
                children
                ${zellijBar}
            }
        }
      '';
      dev = ''
        layout {
            pane split_direction="vertical" {
                pane size="60%" focus=true {
                    command "hx"
                }
                pane split_direction="horizontal" {
                    pane size="60%" { command "fish"; }
                    pane { command "yazi"; }
                }
            }
            ${zellijBar}
        }
      '';
    };
  };

  ############################################################
  ## Yazi - terminal file manager
  ############################################################
  # yazi.toml/keymap.toml/open.sh are live links into the checkout
  # (./yazi/), deployed byte for byte - edits apply on yazi's next start,
  # no rebuild. Nix only manages the package and plugins here.
  #
  # Plugin deps from your old package.toml:
  #   yazi-rs/plugins:git            -> pkgs.yaziPlugins.git (packaged upstream)
  #   yazi-rs/plugins:jump-to-char   -> pkgs.yaziPlugins."jump-to-char" (packaged upstream)
  # Both are now maintained by nixpkgs directly, so the manual
  # rev/hash pins from package.toml are no longer needed.
  programs.yazi = {
    enable = true;
    enableFishIntegration = false; # you use the custom `y` function above instead

    # settings/keymap are not set here: yazi.toml and keymap.toml are the
    # live links below. theme.toml is a symlink theme-switch flips between
    # the per-theme variants generated in desktop/home.nix.

    plugins = {
      git = pkgs.yaziPlugins.git;
      jump-to-char = pkgs.yaziPlugins."jump-to-char";
    };
  };

  xdg.configFile."yazi/yazi.toml".source =
    config.lib.file.mkOutOfStoreSymlink /etc/nixos/yazi/yazi.toml;
  xdg.configFile."yazi/keymap.toml".source =
    config.lib.file.mkOutOfStoreSymlink /etc/nixos/yazi/keymap.toml;
  # Opener for non-text files (see yazi/open.sh): portal-less xdg-open that
  # keeps focus on the terminal. Executable through the link: the file is
  # mode 755 in git.
  xdg.configFile."yazi/open.sh".source = config.lib.file.mkOutOfStoreSymlink /etc/nixos/yazi/open.sh;
}
