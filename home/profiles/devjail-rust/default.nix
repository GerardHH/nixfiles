{ link, ... }:
{
    imports = [
        ../container
        ../../modules/claude.nix
    ];

    claude.settingsFile = link "config/claude/devjail/settings.json";
    claude.instructionsFile = link "config/claude/devjail/CLAUDE.md";
}
