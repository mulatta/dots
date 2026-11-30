include "root" {
  path = find_in_parent_folders("root.hcl")
}

generate "rustfs_credentials" {
  path      = "rustfs_credentials.tf"
  if_exists = "overwrite_terragrunt"

  contents = <<EOT
data "sops_file" "rustfs" {
  source_file = "${get_repo_root()}/vars/per-machine/citra/rustfs/env/secret"
  input_type  = "raw"
}
EOT
}
