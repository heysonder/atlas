---
name: find-and-play-video
description: Finds a video in Atlas from a description, topic, or creator and plays it. Use when the person asks to watch or play something in Atlas without naming an exact video that is already known.
---

# Find and play a video

Atlas is a video player for YouTube content. Use this skill when the person wants to watch something and you first have to work out which video they mean.

## Steps

1. If the person asks for the newest upload from a channel they follow ("play the latest from …"), use **Play Latest From Channel** with that channel and stop.
2. If they want to continue what they were watching, use **Resume Watching** and stop.
3. Otherwise use **Find Videos** with a short search query built from their words: the topic, plus the creator's name if they gave one.
4. Pick the result whose title and uploader best match the request. If two or more results fit equally well, ask which one they mean and read out the titles and uploaders.
5. Use **Play Video** with the chosen video.

## Notes

- If **Find Videos** returns nothing, say so and offer to open the search in Atlas with **Search**.
- Do not download a video unless the person asks for it to be saved offline.
