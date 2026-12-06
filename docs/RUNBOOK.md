# Runbook: copying a stack of discs into Jellyfin

A generic procedure for loading discs, identifying each one with certainty,
copying it, and confirming it landed in the library. It assumes the scripts in
this repository are installed and `disc-to-jellyfin.conf` is set up (see the
README). Replace `Title (Year)` and `Show (Year)` with real names.

## 1. Identify the discs

Run this once per batch, after the drives have spun up. Allow up to about 13
minutes for two drives; MakeMKV's scan is slow.

```bash
sleep 5
for d in sr0 sr1; do
  echo "== $d|$(timeout 60 blkid -o value -s LABEL /dev/$d)|$(timeout 10 blockdev --getsize64 /dev/$d)"
  timeout 300 makemkvcon -r --minlength=300 info dev:/dev/$d \
    | grep -E '^(CINFO:2,|TINFO:[0-9]+,(2|9|10),|SINFO:[0-9]+,0,(19|20),)'
done
```

- Title indexes come from this `--minlength=300` scan. Pick the main feature
  by its runtime; for TV, pick the titles whose runtimes match an episode.
- If a label is generic or ambiguous, do not guess. Ask whoever owns the disc.
  If they do not know either, copy the disc first and confirm the title from
  frames of the opening titles or credits (see the fingerprint snippet in the
  README). A runtime alone has misidentified discs before.
- Do not assume a disc in a drive is the one you saw earlier. Two physical
  discs can carry identical data and labels, so re-run the scan after any
  swap.
- If a disc has both a theatrical and an unrated cut, take the theatrical cut
  unless told otherwise.

## 2. Check the library

```bash
ls "$MOVIES_DIR" | grep -i "title"
ls "$TV_DIR" | grep -i "show"
```

If the title is already
copied, eject the disc and say so. If the new disc is a better version (for
example widescreen over full screen), say so before copying.

## 3. Start the copy

Run it detached so it survives your terminal, one job per drive:

```bash
(setsid nohup ./rip.sh "Title (Year)" IDX dev:/dev/srX >/dev/null 2>&1 &)
(setsid nohup ./rip-tv.sh "Show (Year)" SEASON dev:/dev/srX IDX:EP IDX:EP >/dev/null 2>&1 &)
```

Confirm it is running with `pgrep -af makemkvcon`. For a box set, copy every
disc in the set before marking the set done anywhere you track it.

TV goes in `$TV_DIR` as `Show (Year)/Season NN/Show (Year) - SNNEMM.mkv`. That
folder must be a Jellyfin library of type *TV Shows*; without one the episodes
never appear.

Do not poll. Check `$LOG_DIR/<name>.log` when you need to; it ends with
`RESULT: OK <size> <seconds>` or `RESULT: FAILED`.

## 4. When a copy finishes

1. Read the last line of the log. A `FAILED` result needs action right away:
   look at the MakeMKV output earlier in the same log, clean the disc if it
   shows read errors, and try again.
2. If the disc reported 4:3, run ffmpeg's `cropdetect` on the mkv. If the
   picture is letterboxed inside a 4:3 frame, treat it as widescreen. If it
   is truly full-frame, note it as a stopgap and look for a widescreen copy.
3. Eject the disc (the TV replace flow does this itself) and run
   `./jellyfin-rescan.sh refresh`. Use `./jellyfin-rescan.sh status` to watch
   the scan.
4. When the other drive is still busy, note that one drive is free. When both
   are free, summarize. Do not report the same title twice.

## 5. Replacing a bad episode copy

When an episode that is already in the library turns out to be bad (for
example it is silent, or the wrong audio track is the default), re-copy it
without touching the library until the new file is proven:

```bash
./rip-and-replace.sh --tv "Show (Year)" SEASON dev:/dev/srX IDX:EP [IDX:EP ...]
```

The new rip goes to a staging tree. `verify-and-replace-tv.sh` compares it
with the library file (default audio/subtitle tracks, duration, video-stream
hash, real sound). If every check passes, the old file is moved to
`$REPLACED_DIR/<Show>/` and the new one takes its place. If any check fails,
the library file is left untouched and the job reports `FAILED`.

Verify before trash: only after you have played the new file and are happy
should you delete anything from `$REPLACED_DIR`, and then through your
desktop's trash rather than `rm`.

## 6. Housekeeping

- Keep `disc-to-jellyfin.conf` and `jellyfin.env` out of version control and
  readable only by you (`chmod 600`).
- Never paste or log your MakeMKV registration key or your Jellyfin API key.
