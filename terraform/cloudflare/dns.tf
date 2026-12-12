data "cloudflare_zones" "mulatta_io" {
  name = "mulatta.io"
}

data "terraform_remote_state" "vultr" {
  backend = "s3"
  config = {
    bucket                      = "dots-tfstate"
    key                         = "vultr/terraform.tfstate"
    region                      = "auto"
    access_key                  = local.r2_access_key_id
    secret_key                  = local.r2_secret_access_key
    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_s3_checksum            = true
    use_path_style              = true
    endpoints = {
      s3 = "https://${local.account_id}.r2.cloudflarestorage.com"
    }
  }
}

locals {
  zone_id         = data.cloudflare_zones.mulatta_io.result[0].id
  service_ip      = data.terraform_remote_state.vultr.outputs.service_ipv4
  service_ipv6    = cidrhost("${data.terraform_remote_state.vultr.outputs.service_ipv6}/128", 0)
  mail_domain     = "mail.mulatta.io"
  stalwart_domain = "stalwart.mulatta.io"
  base_domain     = "mulatta.io"
}

resource "cloudflare_dns_record" "ns1_a" {
  zone_id = local.zone_id
  name    = "ns1"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "Cask authoritative DNS primary"
}

resource "cloudflare_dns_record" "ns1_aaaa" {
  zone_id = local.zone_id
  name    = "ns1"
  content = local.service_ipv6
  type    = "AAAA"
  ttl     = 300
  proxied = false
  comment = "Cask authoritative DNS primary"

  lifecycle {
    precondition {
      condition     = local.service_ipv6 != ""
      error_message = "Apply the Vultr stack after IPv6 assignment before publishing ns1 AAAA."
    }
  }
}

# ACME DNS-01 challenges are answered by knot on cask, where each host's TSIG
# key may only write its own record.
resource "cloudflare_dns_record" "acme_ns" {
  zone_id = local.zone_id
  name    = "acme"
  content = "ns1.${local.base_domain}"
  type    = "NS"
  ttl     = 300
  comment = "ACME challenge zone on cask knot"
}

# Names under ts.mulatta.io, each mapped to the host that certifies it
# (clanServices/acme-knot and its mulatta.tailnetNames).
resource "cloudflare_dns_record" "acme_challenge" {
  for_each = { citra = "citra", ovis = "citra" }
  zone_id  = local.zone_id
  name     = "_acme-challenge.${each.key}.ts"
  content  = "${each.value}.acme.${local.base_domain}"
  type     = "CNAME"
  ttl      = 300
  proxied  = false
}

resource "cloudflare_dns_record" "mail_a" {
  zone_id = local.zone_id
  name    = "mail"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "webmail_a" {
  zone_id = local.zone_id
  name    = "webmail"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "stalwart_a" {
  zone_id = local.zone_id
  name    = "stalwart"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "mta_sts_a" {
  zone_id = local.zone_id
  name    = "mta-sts"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "idm_a" {
  zone_id = local.zone_id
  name    = "idm"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

# RustFS Console and S3 API share one origin; cask terminates TLS.
resource "cloudflare_dns_record" "s3_a" {
  zone_id = local.zone_id
  name    = "s3"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "vaultwarden_a" {
  zone_id = local.zone_id
  name    = "vaultwarden"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

# headscale control plane. Must stay DNS-only (proxied = false): the
# Tailscale noise/DERP long-poll connections break behind Cloudflare's proxy.
resource "cloudflare_dns_record" "headscale_a" {
  zone_id = local.zone_id
  name    = "hs"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "hermes_a" {
  zone_id = local.zone_id
  name    = "hermes"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "Hermes dashboard cask ingress"
}

resource "cloudflare_dns_record" "grafana_a" {
  zone_id = local.zone_id
  name    = "grafana"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "Grafana on cask"
}

resource "cloudflare_dns_record" "agentsview_a" {
  zone_id = local.zone_id
  name    = "agentsview"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "agentsview session archive behind cask oauth2-proxy"
}

resource "cloudflare_dns_record" "msgvault_a" {
  zone_id = local.zone_id
  name    = "msgvault"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "msgvault message archive behind cask oauth2-proxy"
}

resource "cloudflare_dns_record" "hindsight_a" {
  zone_id = local.zone_id
  name    = "hindsight"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "Hindsight control plane behind cask oauth2-proxy"
}

resource "cloudflare_dns_record" "metrics_a" {
  zone_id = local.zone_id
  name    = "metrics"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "Monitoring UIs on taps behind cask oauth2-proxy"
}

resource "cloudflare_dns_record" "neko_a" {
  zone_id = local.zone_id
  name    = "neko"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "Neko UI only; media remains on Naru"
}

resource "cloudflare_dns_record" "rss_a" {
  zone_id = local.zone_id
  name    = "rss"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "paperless_a" {
  zone_id = local.zone_id
  name    = "paperless"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "paperless_api_a" {
  zone_id = local.zone_id
  name    = "paperless-api"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "cloud_a" {
  zone_id = local.zone_id
  name    = "cloud"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "video_a" {
  zone_id = local.zone_id
  name    = "video"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "fitness_a" {
  zone_id = local.zone_id
  name    = "fitness"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "SparkyFitness"
}

resource "cloudflare_dns_record" "trek_a" {
  zone_id = local.zone_id
  name    = "trek"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "TREK"
}

resource "cloudflare_dns_record" "home_a" {
  zone_id = local.zone_id
  name    = "home"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "Home Assistant"
}

resource "cloudflare_dns_record" "cache_a" {
  zone_id = local.zone_id
  name    = "cache"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "niks3 read endpoint"
}

resource "cloudflare_dns_record" "mq_a" {
  zone_id = local.zone_id
  name    = "mq"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "gitea-mq merge queue"
}

resource "cloudflare_dns_record" "nixbot_a" {
  zone_id = local.zone_id
  name    = "nixbot"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "nixbot CI on citra, proxied by cask"
}

resource "cloudflare_dns_record" "git_a" {
  zone_id = local.zone_id
  name    = "git"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "Gitea"
}

resource "cloudflare_dns_record" "niks3_a" {
  zone_id = local.zone_id
  name    = "niks3"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "atuin_a" {
  zone_id = local.zone_id
  name    = "atuin"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "upterm_a" {
  zone_id = local.zone_id
  name    = "upterm"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "rad_a" {
  zone_id = local.zone_id
  name    = "rad"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "radicle_mirror_a" {
  zone_id = local.zone_id
  name    = "radicle-mirror"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "apex_a" {
  zone_id = local.zone_id
  name    = "@"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "www_cname" {
  zone_id = local.zone_id
  name    = "www"
  content = local.base_domain
  type    = "CNAME"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "blog_a" {
  zone_id = local.zone_id
  name    = "blog"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "links_a" {
  zone_id = local.zone_id
  name    = "links"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "Linkwarden"
}

resource "cloudflare_dns_record" "chat_a" {
  zone_id = local.zone_id
  name    = "chat"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "Glowing Bear WeeChat client"
}

resource "cloudflare_dns_record" "ntfy_a" {
  zone_id = local.zone_id
  name    = "ntfy"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "relay_a" {
  zone_id = local.zone_id
  name    = "relay"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "blossom_a" {
  zone_id = local.zone_id
  name    = "blossom"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "tasks_a" {
  zone_id = local.zone_id
  name    = "tasks"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_dns_record" "zotero_a" {
  zone_id = local.zone_id
  name    = "zotero"
  content = local.service_ip
  type    = "A"
  ttl     = 300
  proxied = false
  comment = "zhost (self-hosted Zotero sync)"
}

# =============================================================================
# Mail DNS Records (migrated from cloudflare-dns.nix)
# =============================================================================

# MX record
resource "cloudflare_dns_record" "mx" {
  zone_id  = local.zone_id
  name     = "@"
  content  = local.mail_domain
  type     = "MX"
  priority = 10
  ttl      = 300
}

# SPF record - allows mail server and Resend (via AWS SES)
resource "cloudflare_dns_record" "spf" {
  zone_id = local.zone_id
  name    = "@"
  content = "v=spf1 include:amazonses.com mx ~all"
  type    = "TXT"
  ttl     = 300
}

# DMARC record
resource "cloudflare_dns_record" "dmarc" {
  zone_id = local.zone_id
  name    = "_dmarc"
  content = "v=DMARC1; p=quarantine; rua=mailto:dmarc@${local.base_domain}"
  type    = "TXT"
  ttl     = 300
}

# =============================================================================
# Resend DNS Records (outbound relay)
# =============================================================================

# Resend DKIM
resource "cloudflare_dns_record" "resend_dkim" {
  zone_id = local.zone_id
  name    = "resend._domainkey"
  type    = "TXT"
  content = "p=MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDZhMdIzvq/fPFBHZ+Cn7uJij3gNXbBKulXcMm6n2OhA3iGuNJbjAAqDUiB5TxktsOrGNLE66sszpSZsC/JBbtLnMuMpHDnf6QwomDnj1ngwQnivJB6CF5vphgHWb2qRKkbNTNKITwuEWR6LPePATHJ3oFzxQIU3gGeu4261HqpHwIDAQAB"
  ttl     = 300
  comment = "Resend DKIM verification"
}

# Resend return-path MX (for bounce handling)
resource "cloudflare_dns_record" "resend_send_mx" {
  zone_id  = local.zone_id
  name     = "send"
  type     = "MX"
  content  = "feedback-smtp.ap-northeast-1.amazonses.com"
  priority = 10
  ttl      = 300
  comment  = "Resend bounce handling"
}

# Resend return-path SPF
resource "cloudflare_dns_record" "resend_send_spf" {
  zone_id = local.zone_id
  name    = "send"
  type    = "TXT"
  content = "v=spf1 include:amazonses.com ~all"
  ttl     = 300
  comment = "Resend SPF for return-path"
}

# MTA-STS record
resource "cloudflare_dns_record" "mta_sts_txt" {
  zone_id = local.zone_id
  name    = "_mta-sts"
  content = "v=STSv1; id=20250106"
  type    = "TXT"
  ttl     = 300
}

# TLS-RPT record
resource "cloudflare_dns_record" "tlsrpt" {
  zone_id = local.zone_id
  name    = "_smtp._tls"
  content = "v=TLSRPTv1; rua=mailto:tls-reports@${local.base_domain}"
  type    = "TXT"
  ttl     = 300
}

# Autodiscover (Outlook)
resource "cloudflare_dns_record" "autodiscover" {
  zone_id = local.zone_id
  name    = "autodiscover"
  content = local.mail_domain
  type    = "CNAME"
  ttl     = 300
  proxied = false
}

# Autoconfig (Thunderbird)
resource "cloudflare_dns_record" "autoconfig" {
  zone_id = local.zone_id
  name    = "autoconfig"
  content = local.mail_domain
  type    = "CNAME"
  ttl     = 300
  proxied = false
}

# CalDAV SRV record
resource "cloudflare_dns_record" "caldav_srv" {
  zone_id = local.zone_id
  name    = "_caldavs._tcp"
  type    = "SRV"
  ttl     = 300
  data = {
    priority = 0
    weight   = 1
    port     = 443
    target   = local.stalwart_domain
  }
  lifecycle {
    ignore_changes = [priority]
  }
}

# CardDAV SRV record
resource "cloudflare_dns_record" "carddav_srv" {
  zone_id = local.zone_id
  name    = "_carddavs._tcp"
  type    = "SRV"
  ttl     = 300
  data = {
    priority = 0
    weight   = 1
    port     = 443
    target   = local.stalwart_domain
  }
  lifecycle {
    ignore_changes = [priority]
  }
}

output "mail_dns" {
  value = {
    mail_server = local.mail_domain
    ip          = local.service_ip
  }
}
