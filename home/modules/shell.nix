{
    pkgs,
    link,
    ...
}:
{
    imports = [
        ./fzf.nix
    ];

    home.packages = with pkgs; [
        bash-completion
        bat
        carapace
        eza
        navi
        oh-my-posh
        tmux
        zoxide
    ];

    home.file.".bashrc".source = link "config/bashrc";

    xdg.configFile = {
        "bash".source = link "config/bash";
        "navi/cheats".source = link "config/navi/cheats";
        "oh-my-posh".source = link "config/oh-my-posh";
        "tmux".source = link "config/tmux";
    };
}
