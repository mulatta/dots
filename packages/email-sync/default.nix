{
  lib,
  stdenv,
  writeShellApplication,
  isync,
  notmuch,
  afew,
  coreutils,
  gnugrep,
  jq,
  rbw,
  w3m,
  khard,
  libnotify,
  terminal-notifier,
}:

writeShellApplication {
  name = "email-sync";

  runtimeInputs = [
    isync
    notmuch
    afew
    coreutils
    gnugrep
    jq
    rbw
    w3m
    khard
  ]
  ++ lib.optionals stdenv.hostPlatform.isLinux [ libnotify ]
  ++ lib.optionals stdenv.hostPlatform.isDarwin [ terminal-notifier ];

  text = ''
    NOTMUCH_CONFIG="''${NOTMUCH_CONFIG:-$HOME/.config/notmuch/default/config}"
    ISYNC_CONFIG="''${ISYNC_CONFIG:-$HOME/.config/isyncrc}"

    export NOTMUCH_CONFIG

    if [ -z "''${MAILDIR:-}" ]; then
      MAILDIR=$(notmuch config get database.path 2>/dev/null || true)
      MAILDIR="''${MAILDIR:-''${XDG_DATA_HOME:-$HOME/.local/share}/mail}"
    fi

    LOCKDIR="$HOME/.local/state/email-sync.lock"
    mkdir -p "$(dirname "$LOCKDIR")"
    cleanup() { rmdir "$LOCKDIR" 2>/dev/null || true; }
    trap cleanup EXIT
    if ! mkdir "$LOCKDIR" 2>/dev/null; then
      echo "Another email-sync is running, exiting."
      exit 0
    fi

    if ! rbw unlocked 2>/dev/null; then
      echo "rbw vault is locked, attempting unlock with the stored session key..."
      if ! rbw unlock 2>/dev/null; then
        echo "Failed to unlock rbw vault, skipping sync."
        exit 0
      fi
    fi

    # mbsync creates mailboxes but not a MaildirStore's Path.
    grep '^Path ' "$ISYNC_CONFIG" | while read -r _ dir; do
      mkdir -p "''${dir/#\~/$HOME}"
    done

    echo "Syncing emails from IMAP servers..."
    mbsync -c "$ISYNC_CONFIG" -a

    if [ ! -d "$MAILDIR/.notmuch" ]; then
      echo "Initializing notmuch database..."
      notmuch new
    fi

    echo "Indexing new emails..."
    notmuch new

    echo "Tagging emails with afew..."
    afew -tn 2>&1 || true

    echo "Applying retention policies..."
    XDG_CONFIG_HOME="$HOME/.config/afew-cleanup" afew --tag --all 2>&1 || true

    old_count=$(notmuch count 'tag:trash AND date:..3months')
    if [ "$old_count" -gt 0 ]; then
      echo "Permanently deleting $old_count old trashed emails..."
      notmuch search --format=text0 --output=files 'tag:trash AND date:..3months' | xargs -0 rm -f --
      notmuch new --quiet
    fi

    echo "Resyncing after local changes..."
    mbsync -c "$ISYNC_CONFIG" -a || true

    new_query='date:7days.. AND tag:unread AND NOT tag:notified AND NOT tag:trash AND NOT folder:"mulatta/Junk Mail"'
    new_count=$(notmuch count "$new_query")
    if [ "$new_count" -gt 0 ]; then
      echo "Found $new_count new email(s) to notify"

      summary=$(notmuch search --format=json --limit=3 "$new_query" | jq -r '.[].subject // "No subject"' | head -3 | paste -sd ', ' -)
      summary="''${summary:-New messages}"
  ''
  + (
    if stdenv.hostPlatform.isDarwin then
      ''
        # terminal-notifier parses a -message value starting with [ or - as a flag.
        echo "$summary" | terminal-notifier \
          -title "New Mail ($new_count)" \
          -group "email-sync" \
          -sound default || true
      ''
    else
      ''
        notify-send \
          -u normal \
          -i mail-unread \
          "New Mail ($new_count)" \
          "$summary" || true
      ''
  )
  + ''
    notmuch tag +notified -- "$new_query"
    fi

    echo "Email sync complete."
  '';
}
