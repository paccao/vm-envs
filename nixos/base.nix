{ modulesPath, pkgs, ... }:

{
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
  ];

  system.stateVersion = "26.05";

  services.qemuGuest.enable = true;

  users.users.dev = {
    isNormalUser = true;
    home = "/home/dev";
    createHome = true;
  };

  environment.systemPackages = [
    pkgs.mise
  ];

  programs.bash.interactiveShellInit = ''
    eval "$(${pkgs.mise}/bin/mise activate bash)"
  '';

  services.openssh = {
    enable = true;

    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  services.logind.extraConfig = ''
    HandlePowerKey=poweroff
  '';

  networking.firewall.allowedTCPPorts = [ 22 ];
}
