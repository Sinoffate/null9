# Our build of the media library

The Windows and Linux apps get WebRTC from `libwebrtc`, a ready-made library that
`flutter_webrtc` downloads. It decodes H.264 on the processor and has no way to put in another
decoder ([#381](https://github.com/Sinoffate/null9/issues/381)). So we build it ourselves, from
the same commits and with the same scripts, and with two small patches:

| Patch | For | What it does |
| --- | --- | --- |
| `decoder.patch` | [webrtc-sdk/libwebrtc](https://github.com/webrtc-sdk/libwebrtc) | Lets the app give a decoder for H.264. WebRTC's own decoder takes over whenever it can't go on |
| `no_h265.patch` | [webrtc-sdk/webrtc-build](https://github.com/webrtc-sdk/webrtc-build) | Leaves out H.265, which Null9 does not use |

Neither changes WebRTC itself, or anything about keys and encryption. As long as the app gives no
decoder, H.264 is decoded as before.

[The reasons are in a decision record](../../../docs/decisions/0011-own-build-of-the-media-library.md).
The decoder itself is not in here, so that a change to it does not need a new library.

## A new build

Needed after a change to a patch, or for another version of `flutter_webrtc`.

1. For another version, change the two commits in
   [webrtc-build.yml](../../../.github/workflows/webrtc-build.yml). `VERSION` in `webrtc-build`
   has to name the version that `third_party/libwebrtc_version.ini` in `flutter_webrtc` asks
   for. Take the commit of `libwebrtc` that was the newest when that version came out. Make the
   patches fit.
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
