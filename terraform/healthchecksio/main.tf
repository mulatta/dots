# The Discord integration is created in the healthchecks.io project first; the provider cannot authorize it.
data "healthchecksio_channel" "discord" {
  kind = "discord"
}

data "healthchecksio_channel" "email" {
  kind = "email"
}

resource "healthchecksio_check" "taps_alertmanager_watchdog" {
  name = "taps-alertmanager-watchdog"
  desc = "Dead-man switch for the taps vmalert -> Alertmanager pipeline"

  timeout = 15 * 60
  grace   = 10 * 60

  tags = [
    "dots",
    "monitoring",
    "taps",
    "watchdog",
  ]

  channels = [
    data.healthchecksio_channel.discord.id,
    data.healthchecksio_channel.email.id,
  ]
}
