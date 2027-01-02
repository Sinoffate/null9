# Our build of the media library

The Windows and Linux apps get WebRTC from `libwebrtc`, a ready-made library that
`flutter_webrtc` downloads. It decodes H.264 on the processor and has no way to put in another
decoder ([#381](https://github.com/Sinoffate/null9/issues/381)). So we build it ourselves, from
the same commits and with the same scripts, but with a newer Opus and six small patches:

| Patch | For | What it does |
| --- | --- | --- |
| `decoder.patch` | [webrtc-sdk/libwebrtc](https://github.com/webrtc-sdk/libwebrtc) | Lets the app give a decoder for H.264 and one for AV1, where WebRTC's own take over whenever they can't go on, and one for H.265. Takes out the parts of `libwebrtc` that use Windows' own H.265 |
| `av1.patch` | [webrtc-sdk/libwebrtc](https://github.com/webrtc-sdk/libwebrtc) | Puts [two steps of ours](../av1_frames/README.md) around the encryption of AV1, which gives no picture without them |
| `encoded_video.patch` | [webrtc-sdk/libwebrtc](https://github.com/webrtc-sdk/libwebrtc) | Hands the app the frames of a received video as they came, for [a buffer in memory](../stream_buffer/README.md). WebRTC has this itself, for recording in a browser, and the patch only passes it on |
| `other_device.patch` | [webrtc-sdk/libwebrtc](https://github.com/webrtc-sdk/libwebrtc) | Lets the app tell the echo removal what it plays on another device than WebRTC, for [a second sound device](https://github.com/Sinoffate/null9/issues/887) |
| `networks.patch` | [webrtc-sdk/libwebrtc](https://github.com/webrtc-sdk/libwebrtc) | Lets the app say which kind of network to send over, how often to check the way in use, and how soon to give it up, for [changing networks in a call](../../../tests/networks/README.md) |
| `newest_opus.patch` | [webrtc-sdk/webrtc-build](https://github.com/webrtc-sdk/webrtc-build) | Puts Opus 1.6.1 in place of the copy from March 2025 that comes with WebRTC |

None of them changes WebRTC's own code, its encryption, or anything about keys. `av1.patch` changes
where the encryption is attached: AV1 frames get a few fixed bytes after they are encrypted, and
lose them before they are decrypted. Other video passes as it is, and sound never gets there. As long as the app
gives no decoder, H.264 and AV1 are decoded as before, and H.265 is neither offered nor accepted.
Builds up to `webrtc-m150.7871.10-5` have no place for a decoder of AV1.

`libwebrtc` would use Windows' own H.265 encoder and decoder inside the app, which has the keys of
the call. That is why we take those parts out. Nothing in this library can decode H.265 by
itself. Builds up to `webrtc-m150.7871.10-4` have no H.265 at all.

`encoded_video.patch` hands over a frame after it was decrypted and given to the decoder, also when
the decoder refused it. So the app gets nothing that it had no key for, but a frame can be broken.
Only the app can start this, for one track at a time, and
[so far it does for nobody](../stream_buffer/README.md#how-the-app-uses-it).

`other_device.patch` adds the other device's sound to what the echo removal is shown, never to what
WebRTC plays, sends or records. As long as the app hands over nothing, everything passes as it did
before. The app does it [for streams on a speaker of their own](../second_device/README.md).

`networks.patch` passes on settings that WebRTC has itself. They only choose between ways that WebRTC
has already checked with the same media server. As long as the app says nothing, WebRTC chooses as before.

Opus comes from Chromium's `third_party/opus`, at the commit that
[webrtc-build.yml](../../../.github/workflows/webrtc-build.yml) names. That copy has the build file
WebRTC needs, and two small changes that Chromium lists in its `patches` folder. Its licence text
is the same as before. The extras of Opus 1.6 that use machine learning are not in it:
[they did not help](../../../docs/voice-settings.md#the-version-of-opus).

[The reasons are in a decision record](../../../docs/decisions/0011-own-build-of-the-media-library.md).
The decoder itself is not in here, so that a change to it does not need a new library.

## A new build

Needed after a change to a patch or to the headers in `../av1_frames/`, or for another version of `flutter_webrtc`.

1. For another version, change the two commits in
   [webrtc-build.yml](../../../.github/workflows/webrtc-build.yml). `VERSION` in `webrtc-build`
   has to name the version that `third_party/libwebrtc_version.ini` in `flutter_webrtc` asks
   for. Take the commit of `libwebrtc` that was the newest when that version came out. Make the
   patches fit. Once WebRTC itself comes with Opus 1.6.1 or newer (`third_party/opus/README.chromium`
   at Chromium's commit in `DEPS`), remove `newest_opus.patch` and the checkout of Chromium.
2. Open a pull request. "WebRTC build" takes some hours and prints the hashes.
3. Put a new release name, the number of the run and both hashes into `built.json`, in the same
   pull request. A security engineer reviews all of it.
4. After the merge, the same workflow checks the hashes and puts the files on a release of that
   name.
5. Open a second pull request that puts the name and the hashes into
   [app-builds.yml](../../../.github/workflows/app-builds.yml). Until then app builds keep the
   old build.

Two builds from the same commits don't have the same hash, because times and tool versions
get into them. So `built.json` names the run that made the files, and its log shows how.
