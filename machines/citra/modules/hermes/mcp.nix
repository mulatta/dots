{ vars, hostUrl }:
{
  trek.settings = {
    url = "https://trek.mulatta.io/mcp";
    auth = "oauth";
    trust = "full";
  };
  sparkyfitness = {
    token = vars.hermes-sparkyfitness.files.api-key;
    settings = {
      url = "https://fitness.mulatta.io/mcp";
      trust = "full";
    };
  };
  # A search that holds a server's name finds only its tools, and "phone" is for calls.
  screen = {
    token = vars.puppetroid-client-hermes-screen.files.token;
    settings = {
      url = "${hostUrl "puppetroid-screen"}/mcp";
      trust = "full";
    };
  };
  youtube = {
    token = vars.youtube-mcp.files.token;
    settings = {
      url = "${hostUrl "youtube-mcp"}/mcp";
      trust = "untrusted";
    };
    allow = [
      "youtube_list_playlists"
      "youtube_get_playlist"
      "youtube_get_playlist_details"
      "youtube_get_watch_later"
      "youtube_get_liked_videos"
      "youtube_get_watch_history"
      "youtube_list_subscriptions"
      "youtube_get_channel_videos"
      "youtube_get_subscription_feed"
      "youtube_get_home_feed"
      "youtube_get_up_next"
      "youtube_get_notifications"
      "youtube_get_comments"
      "youtube_get_comment_replies"
    ];
  };
}
