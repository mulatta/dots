resource "cloudflare_r2_bucket" "backup" {
  account_id = local.account_id
  name       = "backup"
  location   = "APAC"
}

resource "cloudflare_r2_bucket_lifecycle" "backup" {
  account_id  = local.account_id
  bucket_name = cloudflare_r2_bucket.backup.name
  rules = [{
    id      = "abort-incomplete-multipart-uploads"
    enabled = true
    conditions = {
      prefix = ""
    }
    abort_multipart_uploads_transition = {
      condition = {
        max_age = local.one_day
        type    = "Age"
      }
    }
  }]
}

resource "cloudflare_r2_bucket" "zotero" {
  account_id = local.account_id
  name       = "zotero"
  location   = "APAC"
}

resource "cloudflare_r2_bucket_lifecycle" "zotero" {
  account_id  = local.account_id
  bucket_name = cloudflare_r2_bucket.zotero.name
  rules = [{
    id      = "abort-incomplete-multipart-uploads"
    enabled = true
    conditions = {
      prefix = ""
    }
    abort_multipart_uploads_transition = {
      condition = {
        max_age = local.one_day
        type    = "Age"
      }
    }
  }]
}

resource "cloudflare_r2_bucket" "research" {
  account_id = local.account_id
  name       = "research"
  location   = "APAC"
}

locals {
  one_day     = 24 * 60 * 60
  thirty_days = 30 * local.one_day

  # Rules only match key prefixes, so each finished project is listed.
  research_raw_prefixes = [
    "Inducible-RNA-Regulator/raw/ngs/",
  ]
}

resource "cloudflare_r2_bucket_lifecycle" "research" {
  account_id  = local.account_id
  bucket_name = cloudflare_r2_bucket.research.name
  rules = concat(
    [{
      id      = "abort-incomplete-multipart-uploads"
      enabled = true
      conditions = {
        prefix = ""
      }
      abort_multipart_uploads_transition = {
        condition = {
          max_age = local.one_day
          type    = "Age"
        }
      }
    }],
    [for prefix in local.research_raw_prefixes : {
      id      = "raw-infrequent-access-${trimsuffix(replace(prefix, "/", "-"), "-")}"
      enabled = true
      conditions = {
        prefix = prefix
      }
      storage_class_transitions = [{
        condition = {
          max_age = local.thirty_days
          type    = "Age"
        }
        storage_class = "InfrequentAccess"
      }]
    }],
  )
}

resource "cloudflare_r2_bucket_lock" "research" {
  account_id  = local.account_id
  bucket_name = cloudflare_r2_bucket.research.name
  rules = [for prefix in local.research_raw_prefixes : {
    id      = "raw-lock-${trimsuffix(replace(prefix, "/", "-"), "-")}"
    enabled = true
    prefix  = prefix
    condition = {
      type = "Indefinite"
    }
  }]
}
