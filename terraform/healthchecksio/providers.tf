provider "healthchecksio" {
  api_key = data.sops_file.secrets.data["HEALTHCHECKSIO_API_KEY"]
}
