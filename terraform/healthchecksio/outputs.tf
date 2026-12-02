output "taps_alertmanager_watchdog_ping_url" {
  value     = healthchecksio_check.taps_alertmanager_watchdog.ping_url
  sensitive = true
}
