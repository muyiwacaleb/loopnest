# Changelog

## Unreleased
- Audio playback buffer rewritten (CRing/CPlayer.c): no dropped or repeated samples, sinc resampling, bit for bit when clocks match. (Simulated as C on Linux; compiles on the Mac and passes self-tests; not yet listened to.)
- Fixes: Routing virtual devices had no buffer cushion; app capture could assume the wrong sample rate or read an interface's inputs; flat EQs and unused filters are now bypassed.
- Driver: silence instead of looping old audio when nothing is playing into it (needs Install audio driver again).
- New Desk page (Cmd-0): channels on the left, speakers, Stream, Meeting and Recording on the right, joined by cables you can drag on and remove.
- Echo warning before a call app is sent into the meeting mix (Desk and Console).
- On-screen "Hold to talk" button and Push to talk switch.
- Meters for the Meeting and Recording mixes.
- Fixed: OBS and call apps got silence from LoopNest Stream / Meeting (the feeds were never driven).
- 49 self-tests.

## 0.1.0 (22 Nov 2026)
First packaged version: per-app mixer with FX, virtual audio devices and patchbay (swap/split/merge/mono, feedback check), Stream and Meeting mixes, Audio Unit plug-in inserts on channels and master, recording, scenes, MIDI, decks, soundboard, remote control (HTTP/OSC), Companion and Stream Deck add-ons, LoopNest ON/OFF toggle, Health page and Safe Mode, 34 self-tests.
Known issue at this version: OBS got no sound from LoopNest Stream (fixed in Unreleased).
