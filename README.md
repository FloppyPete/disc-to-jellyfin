# Disc to Jellyfin

A small set of bash scripts and a runbook for copying discs you own into a
[Jellyfin](https://jellyfin.org) library with [MakeMKV](https://www.makemkv.com),
without losing track of which disc is which and without ever overwriting a
library file you have not verified.

It is built for a machine with one or two optical drives and a media disk,
and it is meant to be driven either by hand or by an automation that calls
the scripts and reads their log lines.

## What it does

| Script | Purpose |
| --- | --- |
| `rip.sh` | Copy one title from a disc to `$MOVIES_DIR/Title (Year)/Title (Year).mkv`. |
| `rip-tv.sh` | Copy episodes to `$TV_DIR/Show (Year)/Season NN/Show (Year) - SNNEMM.mkv`. |
| `rip-and-replace.sh` | Re-copy episodes that are already in the library into a staging tree, verify them, and only then swap them in. |
| `verify-and-replace-tv.sh` | The verifier used by the script above: audio and subtitle defaults, duration, video hash, real sound. |
| `jellyfin-rescan.sh` | Trigger (or check) a Jellyfin library scan through its API. |
| `install-media.sh` | One-shot installer for MakeMKV (snap) and Jellyfin (official repo) on Debian/Ubuntu. |
| `lib/` | Shared configuration, helper functions and the optional language filter. |
| `docs/RUNBOOK.md` | The step-by-step procedure for handling a stack of discs. |

Every rip writes a log at `$LOG_DIR/<name>.log` that ends with either
`RESULT: OK <size> <seconds>` or `RESULT: FAILED`, so another program can
tell how it went without parsing MakeMKV output.

## Requirements

- Linux with bash 4+, `curl`, `python3`, `eject`, `blkid` (util-linux) and `flock`.
- [MakeMKV](https://www.makemkv.com) (`makemkvcon`). It is third-party software
  with its own license and registration key; you must supply your own. Nothing
  in this repository contains or manages a key.
- `ffmpeg` and `ffprobe`. By default the scripts use the Jellyfin build in
  `/usr/lib/jellyfin-ffmpeg`; point `FFMPEG_DIR` at any directory containing both.
- A Jellyfin server and an API key (Administration > API Keys) for rescans.
- Only copy discs you own, and only where your local law allows it.

`install-media.sh` installs MakeMKV and Jellyfin on Debian/Ubuntu if you do not
have them yet.

## Setup

```bash
cp disc-to-jellyfin.conf.example disc-to-jellyfin.conf   # edit, or leave blank for defaults
cp jellyfin.env.example jellyfin.env && chmod 600 jellyfin.env   # add JELLYFIN_API_KEY
```

Both copies are in `.gitignore`. Configuration is read in this order: non-empty
environment variables, then non-empty values in `disc-to-jellyfin.conf`, then the
defaults:

| Variable | Default |
| --- | --- |
| `MEDIA_ROOT` | `/srv/media` |
| `MOVIES_DIR` | `$MEDIA_ROOT/Movies` (a Jellyfin *Movies* library) |
| `TV_DIR` | `$MEDIA_ROOT/TV` (a Jellyfin *TV Shows* library) |
| `RIPPING_DIR` | `$MEDIA_ROOT/.ripping` (scratch space for MakeMKV output) |
| `REPLACED_DIR` | `$MEDIA_ROOT/.replaced` (originals parked by `rip-and-replace.sh`) |
| `STATE_DIR` / `LOG_DIR` | `~/.local/state/disc-to-jellyfin` / `$STATE_DIR/logs` |
| `MAKEMKV_BIN` | first `makemkvcon` on `PATH` |
| `FFMPEG_DIR` | `/usr/lib/jellyfin-ffmpeg` |
| `JF_URL` | `http://localhost:8096` |
| `JELLYFIN_ENV_FILE` | `./jellyfin.env` |

Jellyfin only shows TV rips if `TV_DIR` is the path of a library of type
*TV Shows*, so check the library list once.

## How to run

```bash
# 1. identify the disc (see below), then copy a movie title:
./rip.sh "Example Movie (2001)" 0 dev:/dev/sr0

# 2. or episodes: title index on the disc : episode number (a-b for a double episode)
./rip-tv.sh "Example Show (1999)" 1 dev:/dev/sr1 0:5 1:6 2:7-8

# 3. ask Jellyfin to scan
./jellyfin-rescan.sh refresh
./jellyfin-rescan.sh status
```

Set `RIP_KEEP_LANG=eng` (or another language code) to keep only that audio
and subtitle language; by default every track is kept. If a disc has no audio
in the requested language the file is kept unchanged.

## Identify the disc before you copy it

Never trust a drive label or a runtime alone. Two different discs can look
alike, and two physical discs can carry identical labels and data.

1. **Ask the disc what it is**, once per drive, after the disc has spun up:

   ```bash
   for d in sr0 sr1; do
     echo "== $d | $(timeout 60 blkid -o value -s LABEL /dev/$d) | $(timeout 10 blockdev --getsize64 /dev/$d)"
     timeout 300 makemkvcon -r --minlength=300 info dev:/dev/$d \
       | grep -E '^(CINFO:2,|TINFO:[0-9]+,(2|9|10),|SINFO:[0-9]+,0,(19|20),)'
   done
   ```

   `blkid` gives the volume label and `blockdev` the size. The `makemkvcon`
   lines give the disc name, each title's name, duration and size, and the
   video geometry. Title indexes come from this scan; pick the main feature
   by runtime, and for TV pick the titles that match episode length.

2. **Fingerprint frames when a label is generic or you are unsure.** Compare
   a few tiny frames from the new copy (or the disc, if you can read it
   decrypted) against the same file in your library. Frames at 120, 900 and
   1800 seconds, scaled to 64x48 grayscale, are enough to tell different
   cuts and different shows apart. The snippet is in *Frame fingerprint
   snippet* below. Commercial DVD VOBs are usually encrypted, so frames
   normally have to come from the finished mkv.

3. **Check the library first** so you do not copy a title twice, and say so
   if a new disc is a better version (widescreen over full screen, for example).

## Frame fingerprint snippet

```bash
fingerprint() {   # fingerprint FILE PREFIX
  for t in 120 900 1800; do
    ffmpeg -nostdin -loglevel error -y -ss "$t" -i "$1" -frames:v 1 \
      -vf scale=64:48 -pix_fmt gray -f rawvideo "$2_$t.raw"
  done
}
compare() {       # compare PREFIX_A PREFIX_B
  python3 - "$1" "$2" <<'PY'
import sys
worst = 0.0
for t in (120, 900, 1800):
    a = open(f"{sys.argv[1]}_{t}.raw", "rb").read()
    b = open(f"{sys.argv[2]}_{t}.raw", "rb").read()
    if len(a) != 3072 or len(b) != 3072:
        sys.exit(f"missing frame at {t}s (file shorter than that?)")
    worst = max(worst, sum(abs(x - y) for x, y in zip(a, b)) / 3072)
print(f"max mean difference: {worst:.2f} ->", "MATCH" if worst < 10 else "DIFFERENT")
PY
}
fingerprint new.mkv /tmp/new
fingerprint library.mkv /tmp/lib
compare /tmp/new /tmp/lib        # under 10 is a match
```

## Verify before trash

Nothing here deletes a library file. `rip-and-replace.sh` re-copies episodes
into a staging tree (`$RIPPING_DIR/replace-stage`), then
`verify-and-replace-tv.sh` must pass **all** of these before anything moves:

- the new file's default audio track has the expected language and codec
  (`RIP_AUDIO_LANG`, default `eng`; `RIP_AUDIO_CODEC`, default `ac3`) and no
  other audio track is marked default;
- the default subtitle track has the expected language (`RIP_SUB_LANG`,
  default `eng`; set `none` to skip);
- durations agree within `RIP_MAX_DUR_DIFF` seconds (default 2.0);
- the SHA-256 of the video stream matches the existing library file, which
  proves it is the same episode;
- `volumedetect` finds real sound (not `-inf`) on the first audio track.

Only then is the old file moved to `$REPLACED_DIR/<Show>/` and the new one
moved to the library path, under a lock so two drives cannot interleave. On
any failure the library file is left exactly where it was. Deleting the
parked originals is a manual step you take later, once you have looked at the
result; prefer your desktop's trash (`gio trash`) over `rm`.

```bash
./rip-and-replace.sh --tv "Example Show (1999)" 1 dev:/dev/sr0 0:1 1:2 2:3
```

Set `RIP_NOTIFY_CMD` to a program that takes `NAME STATE DRIVE DETAIL` to be
told when a job finishes; the last job to finish also triggers one Jellyfin
rescan. Other tunables: `RIP_STALL_SECS` (kill a rip with no output growth,
default 600), `RIP_READERR_MAX` (read errors before aborting, default 25),
`RIP_SCAN_TIMEOUT`, `RIP_REMUX_TIMEOUT`, `RIP_POLL_SECS`.

## Layout

```
rip.sh  rip-tv.sh  rip-and-replace.sh  verify-and-replace-tv.sh
jellyfin-rescan.sh  install-media.sh
lib/config.sh  lib/rip-common.sh  lib/remux.sh
disc-to-jellyfin.conf.example  jellyfin.env.example
docs/RUNBOOK.md
```

## License

MIT, see [LICENSE](LICENSE).
