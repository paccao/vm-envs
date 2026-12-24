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
      extraGroups = [ "users" ];
    };
  };
  security.sudo.wheelNeedsPassword = true;

  # Plain mode skips the guest agent, but boot initialization must still run.
  systemd.services.lima-init.wantedBy = [ "multi-user.target" ];
  systemd.services.lima-guestagent.enable = lib.mkForce false;

  # Enable Nix flakes inside the guest.
  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    trusted-users = [ ];
  };

  # Install mise and activate it for interactive bash shells.
  environment.systemPackages = [
    pkgs.mise
  ];

  programs.bash.interactiveShellInit = ''
    eval "$(${pkgs.mise}/bin/mise activate bash)"
  '';

  # Permit key-only SSH for dev and disable agent and X11 forwarding.
  services.openssh = {
    enable = true;

    settings = {
      AllowUsers = [ "dev" ];
      PubkeyAuthentication = true;
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      AllowAgentForwarding = false;
      X11Forwarding = false;
      MaxAuthTries = 3;
    };
  };

  services.logind.settings.Login = {
    HandlePowerKey = "poweroff";
  };

  networking.firewall.allowedTCPPorts = [ 22 ];
}
