{
    config,
    lib,
    pkgs,
    link,
    ...
}:
{
    options.claude = {
        settingsFile = lib.mkOption {
            type = lib.types.path;
            default = link "config/claude/settings.json";
            description = "Claude Code's user settings, linked at ~/.claude/settings.json.";
        };
        instructionsFile = lib.mkOption {
            type = lib.types.path;
            default = link "config/claude/CLAUDE.md";
            description = "Claude Code's user instructions, linked at ~/.claude/CLAUDE.md.";
        };
    };

    config = {
        home.packages = with pkgs; [
            claude-code
            claude-agent-acp
            jq
        ];

        # Link only actuall settings, so that claude-code can dump its own data in .claude folder
        home.file = {
            ".claude/CLAUDE.md".source = config.claude.instructionsFile;
            ".claude/keybindings.json".source = link "config/claude/keybindings.json";
            ".claude/settings.json".source = config.claude.settingsFile;
            ".claude/statusline.sh".source = link "config/claude/statusline.sh";

            # Agent Skills. One link per skill, so skills that agents installs themselves
            # stay out of the repo.
            ".claude/skills/first-pass-review".source = link "config/agents/skills/first-pass-review";
        };
    };
}
