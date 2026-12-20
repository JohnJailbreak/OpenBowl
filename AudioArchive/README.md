# Heisman 27 audio

The game plays offline. Xcode copies [CollegeAudio](../Sources/CollegeAudio) as one resource folder. This directory contains the recording index and build tools and stays outside the app.

- **CFB27_Search.csv.gz** contains all 106,967 source rows. Each clip ID points to a ZIP and a member path. Use event, team, active channel and situation fields together. Automatic transcripts can mishear team names and numbers.
- **archives.json** identifies the 19 original ZIPs by size, clip count and SHA-256. The project owner keeps those ZIPs separately.
- **selection.json** lists each active group and its source IDs. Numeric suffixes use Heisman team IDs. The school mappings use the archive's team labels and the band selections for `Touchdown_First`. Two schools share a band clip.
- **import_audio.py** searches the index with Python 3. It accepts the canonical ZIP names and the supplied filenames ending in `(1).zip`. Rebuilding requires FFmpeg with Opus input and AAC output. The checked-in app resources are ready for a normal Xcode build.

## Find recordings

Run these commands at the repository root. The search matches every term, ignoring case, and requires only the compressed index.

```sh
python3 AudioArchive/import_audio.py search "Florida State" "Touchdown"
python3 AudioArchive/import_audio.py search "EA Trax selection"
python3 AudioArchive/import_audio.py search CFB024952
```

## Audition and rebuild

Set the directory to the local folder holding the source ZIPs. Verify them before rebuilding. Extract only the individual originals you want to hear.

```sh
AUDIO_DIR="/path/to/recordings"
python3 AudioArchive/import_audio.py verify --archives "$AUDIO_DIR"
python3 AudioArchive/import_audio.py extract CFB024952 --archives "$AUDIO_DIR" --output /tmp/heisman-audition
python3 AudioArchive/import_audio.py build --archives "$AUDIO_DIR" --output /tmp/heisman-audio
```

Edit the selection after checking the audio and its context. Build into a clean folder, then replace the contents of `Sources/CollegeAudio` together. Add a matching Swift trigger for any new group. Keep the simulator coverage checks in sync if changing team or playlist counts. Avoid committing the ZIPs, scratch files or unselected originals.

## Playback

The title loops until Tap to Start. The menu shuffles 57 full tracks without repeating a song during a rotation. The field mix is limited to interactive College Exhibition. Each scoring school with a matching recording gets its own call and a six-second band excerpt. Other schools get a generic call. The opening kick has 46 school matches and a general fallback.

Songs are stereo M4A files. Each short sound in a bank is also a complete AAC M4A file. To read a clip, use the bank, byte offset and length in `catalog.json`. The builder selects the active channels, folds quad crowd recordings to stereo, lifts crowd beds by 11 dB, trims quiet lead-ins on short cues and fades band clips. No network connection or source archive is required at runtime.
