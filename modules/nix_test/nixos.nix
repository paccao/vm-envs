{ lib, ... }:

let
  authorizedKey = builtins.getEnv "VM_AUTHORIZED_KEY";
in
{
  users.users.dev.openssh.authorizedKeys.keys =
    lib.optional (authorizedKey != "") authorizedKey;
}
