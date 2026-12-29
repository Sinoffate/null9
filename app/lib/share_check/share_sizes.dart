import '../call/share_support.dart';

/// The sizes that people can pick for a share, by the shape of the picture. They can also
/// type any other height.
const shareSizes = <String, List<PictureSize>>{
  'Normal (16:9)': [
    (width: 3840, height: 2160),
    (width: 2560, height: 1440),
    (width: 1920, height: 1080),
    (width: 1600, height: 900),
    (width: 1280, height: 720),
    (width: 960, height: 540),
    (width: 640, height: 360),
  ],
  // What screens and games call 21:9 is a little wider or narrower than that.
  'Ultrawide (21:9)': [
    (width: 5120, height: 2160),
    (width: 3840, height: 1600),
    (width: 3440, height: 1440),
    (width: 2560, height: 1080),
    (width: 1720, height: 720),
  ],
};

/// The frame rates that people can pick. They can also type any other.
const shareFrameRates = [240, 165, 144, 120, 90, 60, 30, 24, 15];
