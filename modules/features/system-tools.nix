{
  flake.modules.homeManager.system-tools = { pkgs, ... }: {
    home.packages = with pkgs; [
      openssl
      unzip
      zip
    ];
    programs.btop.enable = true;
    programs.fastfetch.enable = true;
  };
}
