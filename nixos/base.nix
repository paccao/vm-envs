{ lib, modulesPath, pkgs, ... }:

{
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
  ];

  system.stateVersion = "26.05";

  # Lima boot initialization configures the guest from instance metadata.
  services.lima.enable = true;

  # Declare the login user and permit Lima's boot-time account updates.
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

  # Plain mode skips the guest agent, but boot initialization must still run.
  systemd.services.lima-init.wantedBy = [ "multi-user.target" ];
  systemd.services.lima-guestagent.enable = lib.mkForce false;

  # Enable flakes and allow wheel administrators to use the Nix daemon.
  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    trusted-users = [ "@wheel" ];
  };

  # Install mise and activate it for interactive bash shells.
  environment.systemPackages = [
    pkgs.mise
  ];

  programs.bash.interactiveShellInit = ''
    eval "$(${pkgs.mise}/bin/mise activate bash)"
  '';

  # Permit key-only SSH login and disable root login.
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
