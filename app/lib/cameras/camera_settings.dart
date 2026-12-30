import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../call/cameras.dart';
import '../state/settings.dart';
import 'camera_choices.dart';
import 'camera_preview.dart';

/// Which camera to use and how good its picture is, with a look at it that nobody shares.
class CameraSettings extends StatefulWidget {
  const CameraSettings({
    super.key,
    required this.cameras,
    required this.settings,
  });

  final Cameras cameras;
  final Settings settings;

  @override
  State<CameraSettings> createState() => _CameraSettingsState();
}

class _CameraSettingsState extends State<CameraSettings> {
  /// Null while the person does not look at it.
  OwnCamera? _own;

  /// A phone has one camera at a time. A look at it here would be the one that others see,
  /// and "Turn around" would turn that.
  bool get _isTaken =>
      widget.cameras.isOn && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    widget.cameras.addListener(_onCameras);
  }

  void _onCameras() {
    if (_isTaken && _own != null) return _toggle();
    setState(() {});
  }

  @override
  void dispose() {
    widget.cameras.removeListener(_onCameras);
    _own?.dispose();
    super.dispose();
  }

  void _toggle() => setState(() {
    final own = _own;
    _own = own == null ? OwnCamera(widget.cameras, widget.settings) : null;
    own?.dispose();
  });

  static String _inWords(CameraQuality quality) => '${quality.height}p';

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final isPhone = Theme.of(context).platform == TargetPlatform.android;
    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Semantics(
            header: true,
            child: Text('Camera', style: text.titleMedium),
          ),
          FilledButton.tonal(
            onPressed: _isTaken ? null : _toggle,
            child: Text(_own == null ? 'Test camera' : 'Stop the test'),
          ),
          if (_own case final own?)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: OwnCameraView(camera: own, isPhone: isPhone),
            )
          else
            Text(
              _isTaken
                  ? 'Your camera is on in a call. Stop it there first.'
                  : isPhone
                  ? 'Only you see it.'
                  : 'Only you see it. You can choose another camera there.',
              style: text.bodySmall,
            ),
          Text('Best picture to send', style: text.titleSmall),
          SegmentedButton<CameraQuality>(
            segments: [
              for (final quality in CameraQuality.values)
                ButtonSegment(value: quality, label: Text(_inWords(quality))),
            ],
            selected: {widget.settings.cameraQuality},
            onSelectionChanged: (chosen) {
              widget.settings.cameraQuality = chosen.first;
              _own?.open();
            },
          ),
          Text(
            'A better picture needs more of your connection. It counts from the '
            'next time you turn your camera on. A server can allow less.',
            style: text.bodySmall,
          ),
          if (isPhone)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Load cameras on mobile data'),
              subtitle: const Text(
                'Otherwise, they wait until you press "Show cameras" in a '
                'call.',
              ),
              value: widget.settings.loadsCamerasOnMobileData,
              onChanged: (loads) =>
                  widget.settings.loadsCamerasOnMobileData = loads,
            ),
        ],
      ),
    );
  }
}
