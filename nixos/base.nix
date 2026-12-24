{ lib, modulesPath, pkgs, ... }:

{
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
  ];

  system.stateVersion = "26.05";

  services.lima.enable = true;

  users = {
    mutableUsers = true;
    users.dev = {
      uid = 1000;
      isNormalUser = true;
      home = "/home/dev";
      createHome = true;
      shell = pkgs.bash;
      extraGroups = [ "wheel" "users" ];
    };
  };
  security.sudo.wheelNeedsPassword = false;

  systemd.services.lima-init.wantedBy = [ "multi-user.target" ];
  systemd.services.lima-guestagent.enable = lib.mkForce false;

  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    trusted-users = [ "@wheel" ];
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

  services.logind.settings.Login = {
    HandlePowerKey = "poweroff";
  };

  networking.firewall.allowedTCPPorts = [ 22 ];
}
