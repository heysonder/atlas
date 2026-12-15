---
name: save-video-for-later
description: Saves a video to one of the person's Atlas playlists, optionally downloading it for offline viewing. Use when the person asks to save, queue, bookmark, or add a video to a playlist or to watch later in Atlas.
---

# Save a video for later

Use this skill when the person wants to keep a video instead of watching it now.

## Steps

1. Work out which video they mean.
   - If they say "this" while a video is on screen or playing in Atlas, use that video.
   - Otherwise use **Find Videos** with a short query from their description and pick the best match. Ask if several results fit equally well.
2. Work out which playlist to use.
   - If they named a playlist, use it. A playlist that does not exist yet is created automatically when the video is added.
   - If they did not name one, use "Watch Later".
3. Use **Add to Playlist** with the video and the playlist.
4. Only if they asked for it to be available offline, use **Download Video** with the same video.

## Notes

- **Add to Playlist** reports when the video is already in the playlist. Pass that on instead of adding it again.
- Confirm what was saved and where, in one sentence.
