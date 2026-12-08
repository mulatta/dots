{
  clan = {
    meta = {
      name = "seungwon";
      domain = "clan";
    };

    inventory = {
      tags =
        { config, ... }:
        {
          retired = [ "pint" ];
          backup = builtins.filter (name: name != "pint") config.nixos;
          wireguard-peers = builtins.filter (name: name != "cask") config.nixos;
          monitored = builtins.filter (name: !builtins.elem name config.retired) config.nixos;
        };

      machines = {
        rhesus = {
          machineClass = "darwin";
          deploy.targetHost = "root@rhesus.x";
        };
        malt = {
          machineClass = "nixos";
          deploy.targetHost = "root@malt.x";
        };
        citra = {
          machineClass = "nixos";
          deploy.targetHost = "root@citra.x";
        };
        taps = {
          machineClass = "nixos";
          deploy.targetHost = "root@taps.x";
        };
        cask = {
          machineClass = "nixos";
          deploy.targetHost = "root@cask.x";
        };
        pint = {
          machineClass = "nixos";
          deploy.targetHost = "root@pint.x";
        };
      };

      instances = {
        users-root = {
          module.name = "users";
          module.input = "clan-core";
          roles.default.tags.nixos = { };
          roles.default.settings = {
            user = "root";
            prompt = false;
            groups = [
              "wheel"
              "networkmanager"
            ];
          };
        };

        # citra's GNOME remote login asks for a password; other hosts stay key-only.
        users-seungwon = {
          module.name = "users";
          module.input = "clan-core";
          roles.default.machines.citra = { };
          roles.default.settings.user = "seungwon";
        };

        # WireGuard VPN - cask is the production controller
        wireguard = {
          module.name = "wireguard";
          module.input = "clan-core";

          roles.controller.settings.domain = "x";
          roles.peer.settings.domain = "x";

          roles.controller.machines.cask = {
            settings = {
              endpoint = "cask.i";
              port = 51820;
            };
          };
          # Recreated taps joins as an ordinary peer. Naru remains the
          # independent recovery path instead of maintaining a second public IP.
          roles.peer.settings.controller = "cask";
          roles.peer.tags.wireguard-peers = { };
          roles.peer.machines.rhesus.settings.controller = "cask";
        };

        # Internet-reachable bootstrap identities
        internet = {
          module.name = "internet";
          module.input = "clan-core";
          roles.default.machines.cask.settings.host = "cask.i";
        };

        rustic-r2 = {
          module.name = "rustic";
          module.input = "self";
          roles.client.settings.bucket = "backup";
          roles.client.tags.backup = { };
          roles.client.extraModules = [ ../nixosModules/rustic ];
        };

        acme-knot = {
          module.name = "acme-knot";
          module.input = "self";
          roles.server.machines.cask = { };
          roles.client.machines.citra = { };
        };

        monitoring = {
          module.name = "monitoring";
          module.input = "self";
          roles.server.machines.taps = { };
          roles.agent.tags.monitored = { };
          roles.viewer.machines = {
            cask = { };
            rhesus = { };
          };
        };

        # SSH certificate-based authentication
        sshd = {
          module.name = "sshd";
          module.input = "clan-core";
          roles.server.tags.nixos = { };
          roles.server.settings = {
            certificate.searchDomains = [
              "i" # Internet bootstrap
              "x" # WireGuard mesh
              "n" # Tinc mesh
              "local" # mDNS/Bonjour
            ];
          };
          roles.client.tags.nixos = { };
          roles.client.settings = {
            certificate.searchDomains = [
              "i" # Internet bootstrap
              "x" # WireGuard mesh
              "n" # Tinc mesh
              "local" # mDNS/Bonjour
            ];
          };
          roles.client.extraModules = [
            ../nixosModules/ssh.nix
          ];
        };
      };
    };
  };
}
