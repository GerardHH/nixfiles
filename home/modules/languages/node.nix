{ pkgs, ... }:
{
    languages.node = {
        packages = [ pkgs.nodejs ];
        # A runtime, not a language edited here: no server, grammar or filetype.
        grammars = [ ];
        filetypes = [ ];
    };
}
