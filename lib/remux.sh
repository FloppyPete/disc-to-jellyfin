# shellcheck shell=bash
# d2j_finish IN OUT
#   Move a freshly ripped mkv (IN) to its final path (OUT). When RIP_KEEP_LANG
#   is set (e.g. eng) and the file has audio in other languages, remux it
#   keeping only video, audio in that language and subtitles in that language.
#   If the file has no audio in that language, it is moved unchanged.
#   Needs $FFMPEG_DIR (from lib/config.sh).
d2j_finish() {
  local in="$1" out="$2" keep="${RIP_KEEP_LANG:-}" ff="$FFMPEG_DIR"
  local -a submap=()
  if [ -n "$keep" ] \
     && "$ff/ffprobe" -v error -show_entries stream_tags=language -select_streams a -of csv=p=0 "$in" | grep -qv "^$keep\$"; then
    if "$ff/ffprobe" -v error -show_entries stream_tags=language -select_streams s -of csv=p=0 "$in" | grep -qx "$keep"; then
      submap=(-map "0:s:m:language:$keep")
    fi
    if "$ff/ffmpeg" -nostdin -loglevel error -i "$in" -map 0:v -map "0:a:m:language:$keep" "${submap[@]}" -c copy "$out"; then
      rm -f "$in"
      return 0
    fi
    rm -f "$out"   # no audio in that language: fall through and keep the original
  fi
  mv "$in" "$out"
}
