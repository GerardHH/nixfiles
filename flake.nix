{
    description = "Personal dotfiles, managed with Home Manager";

    inputs = {
        nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
        nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
        home-manager = {
            url = "github:nix-community/home-manager/release-26.05";
            inputs.nixpkgs.follows = "nixpkgs";
        };
        fzf-tab-completion = {
            url = "github:lincheney/fzf-tab-completion";
            flake = false;
        };
        nixgl = {
            url = "github:nix-community/nixGL";
            inputs.nixpkgs.follows = "nixpkgs";
        };
        sops-nix = {
            url = "github:Mic92/sops-nix";
            inputs.nixpkgs.follows = "nixpkgs";
        };
        devjail = {
            url = "path:./devjail";
            inputs.nixpkgs.follows = "nixpkgs";
            inputs.home-manager.follows = "home-manager";
        };

        # nvim plugins that nixpkgs lacks. home/modules/nvim.nix builds them with
        # buildVimPlugin next to the ones it takes from nixpkgs-unstable; these are
        # sources only, so `flake = false` keeps their own flakes (if any) out of
        # our lock file. `nix-update.sh` moves them along with everything else.
        agentic-nvim = {
            url = "github:carlos-algms/agentic.nvim";
            flake = false;
        };
        nvim-recorder = {
            url = "github:chrisgrieser/nvim-recorder";
            flake = false;
        };
        vim-highlighter = {
            url = "github:azabiong/vim-highlighter";
            flake = false;
        };
        # TODO: Proposed to go (docs/devjail.md, "nvim's plugins through Nix"): nvim's own
        # syntax/log.vim, and rumdl's table alignment on save. Kept until decided,
        # so the switch to Nix doesn't drop them on the side.
        log-highlight-nvim = {
            url = "github:fei6409/log-highlight.nvim";
            flake = false;
        };
        markdown-table-mode-nvim = {
            url = "github:Kicamon/markdown-table-mode.nvim";
            flake = false;
        };
    };

    outputs =
        {
            nixpkgs,
            # The flake's own outputs, for the images of its profiles.
            self,
            nixpkgs-unstable,
            home-manager,
            fzf-tab-completion,
            nixgl,
            sops-nix,
            devjail,
            agentic-nvim,
            nvim-recorder,
            vim-highlighter,
            log-highlight-nvim,
            markdown-table-mode-nvim,
            ...
        }:
        let
            system = "x86_64-linux";

            unstable = import nixpkgs-unstable {
                inherit system;
                # Only allow specific proprietary packages
                config.allowUnfreePredicate =
                    pkg:
                    builtins.elem (nixpkgs-unstable.lib.getName pkg) [
                        "claude-code"
                        # nvim plugins (home/modules/nvim.nix) whose repositories have
                        # no license, which nixpkgs counts as unfree.
                        "git-conflict.nvim"
                        "vim-qml"
                    ];
            };

            pkgs = import nixpkgs {
                inherit system;
                config.allowUnfreePredicate =
                    pkg:
                    builtins.elem (nixpkgs.lib.getName pkg) [
                        "keymapp"
                    ];
                overlays = [
                    nixgl.overlays.default
                    (_final: _prev: { inherit (unstable) claude-code; })
                ];
            };

            mkHome =
                {
                    username,
                    modules,
                }:
                home-manager.lib.homeManagerConfiguration {
                    inherit pkgs;
                    extraSpecialArgs = {
                        # unstable: nvim's plugins and grammars (home/modules/nvim.nix),
                        # which follow nixpkgs-unstable rather than the release.
                        # devjail: its host module, for home/modules/devjail.nix.
                        inherit
                            username
                            fzf-tab-completion
                            sops-nix
                            unstable
                            devjail
                            ;
                        dotfilesDir = "/home/${username}/nixfiles";
                        # Sources of the nvim plugins nixpkgs lacks, keyed by lazy.nvim's
                        # name for them (the repository's basename), which is also the
                        # name nvim.nix links them under.
                        nvimPluginSources = {
                            "agentic.nvim" = agentic-nvim;
                            "nvim-recorder" = nvim-recorder;
                            "vim-highlighter" = vim-highlighter;
                            "log-highlight.nvim" = log-highlight-nvim;
                            "markdown-table-mode.nvim" = markdown-table-mode-nvim;
                        };
                    };
                    modules = [ ./home/common.nix ] ++ modules;
                };
        in
        {
            packages.${system} = {
                nix-image-container = devjail.lib.mkNixImage {
                    homeConfiguration = self.homeConfigurations.container.extendModules {
                        modules = [ devjail.homeModules.devjail ];
                    };
                };
                nix-image-devjail-rust = devjail.lib.mkNixImage {
                    homeConfiguration = self.homeConfigurations.devjail-rust;
                };
            };
            checks.${system} = {
                inherit (self.packages.${system}) nix-image-container nix-image-devjail-rust;
            }
            // nixpkgs.lib.mapAttrs' (
                check_name: check: nixpkgs.lib.nameValuePair "devjail-${check_name}" check
            ) devjail.checks.${system};

            homeConfigurations = {
                container = mkHome {
                    username = "ubuntu";
                    modules = [ ./home/profiles/container ];
                };

                devjail-rust = mkHome {
                    username = "ubuntu";
                    modules = [
                        ./home/profiles/devjail-rust
                        devjail.homeModules.devjail
                    ];
                };

                lely = mkHome {
                    username = "gerard";
                    modules = [ ./home/profiles/lely ];
                };

                personal = mkHome {
                    username = "gerard";
                    modules = [ ./home/profiles/personal ];
                };
            };
        };
}
