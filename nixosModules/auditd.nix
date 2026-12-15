{ config, lib, ... }:
let
  nginxUid = toString config.ids.uids.nginx;
in
{
  security.audit = {
    enable = true;
    # The default 1024 overflowed and dropped events on busy hosts.
    backlogLimit = 8192;
    rules = [
      # systemd sandboxing emits high-volume BPF records we do not act on.
      "-a always,exclude -F msgtype=BPF"

      "-w /var/log/wtmp -p wa -k session"
      "-w /var/log/btmp -p wa -k session"

      "-w /etc/ssh/sshd_config -p wa -k sshd_config"

      "-w /etc/passwd -p wa -k identity"
      "-w /etc/shadow -p wa -k identity"
      "-w /etc/group -p wa -k identity"
      "-w /etc/sudoers -p wa -k privilege"
      "-w /etc/sudoers.d -p wa -k privilege"

      "-a always,exit -F arch=b64 -S init_module,finit_module,delete_module -k kernel_module"

      # nginx workers never exec, so any exec means a compromised worker.
      "-a always,exit -F arch=b64 -S execve,execveat -F uid=${nginxUid} -k nginx_exec"
    ]
    ++ lib.optional config.nixpkgs.hostPlatform.isx86_64 "-a always,exit -F arch=b32 -S execve,execveat -F uid=${nginxUid} -k nginx_exec";
  };

  security.auditd.enable = true;

  security.auditd.settings = {
    max_log_file = 50;
    num_logs = 5;
    max_log_file_action = "ROTATE";
  };
}
