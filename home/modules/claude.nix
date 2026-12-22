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
            # The adapter fences a command's output (and every error) in a plain
            # ``` block, so output that has a ``` line of its own (a Markdown file
            # read with cat or sed, a git diff of one) closes the fence early, and
            # the fence's own closing ``` then opens a block that never ends: the
            # rest of agentic's chat renders as code (green). Its `markdownEscape`
            # already sizes the fence for Read's output; use it for these too, and
            # let it also count fences indented by up to three spaces, which
            # Markdown accepts as closing ones (a git diff's context lines).
            # Check after an update whether upstream did this; drop it then.
            (claude-agent-acp.overrideAttrs (previous_attributes: {
                postPatch = (previous_attributes.postPatch or "") + ''
                    substituteInPlace src/tools.ts \
                        --replace-fail '/^```+/gm' '/(?<=^ {0,3})```+/gm' \
                        --replace-fail '`\`\`\`console\n''${output.trimEnd()}\n\`\`\``' \
                            'markdownEscape(output.trimEnd()).replace(/^`+/, "$&console")' \
                        --replace-fail '`\`\`\`\n''${content}\n\`\`\``' 'markdownEscape(content)' \
                        --replace-fail '`\`\`\`\n''${text}\n\`\`\``' 'markdownEscape(text)' \
                        --replace-fail '`\`\`\`\n''${content.text}\n\`\`\``' 'markdownEscape(content.text)'
                '';
            }))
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
