import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

late List<CameraDescription> cameras;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  cameras = await availableCameras();
  runApp(const BlinkApp());
}

class BlinkApp extends StatefulWidget {
  const BlinkApp({Key? key}) : super(key: key);

  @override
  State<BlinkApp> createState() => _BlinkAppState();
}

class _BlinkAppState extends State<BlinkApp> with WidgetsBindingObserver {
  CameraController? _controller;
  final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(enableClassification: true, performanceMode: FaceDetectorMode.fast),
  );

  bool _isDetecting = false;
  final List<DateTime> _blinkTimestamps = [];
  double _dimmerOpacity = 0.0;
  bool _showWarning = false;
  Timer? _restoreTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _restoreTimer?.cancel();
    _controller?.dispose();
    _faceDetector.close();
    super.dispose();
  }

  Future<void> _initCamera() async {
    if (cameras.isEmpty) return;
    final cam = cameras.first;
    _controller = CameraController(cam, ResolutionPreset.low, enableAudio: false);
    try {
      await _controller!.initialize();
      await _controller!.startImageStream(_processCameraImage);
      setState(() {});
    } catch (e) {
      debugPrint('Camera init error: $e');
    }
  }

  Future<void> _processCameraImage(CameraImage image) async {
    if (_isDetecting) return;
    _isDetecting = true;
    try {
      final WriteBuffer allBytes = WriteBuffer();
      for (final Plane plane in image.planes) {
        allBytes.putUint8List(plane.bytes);
      }
      final bytes = allBytes.done().buffer.asUint8List();

      final Size imageSize = Size(image.width.toDouble(), image.height.toDouble());

      final inputImageData = InputImageData(
        size: imageSize,
        imageRotation: InputImageRotation.rotation0deg,
        inputImageFormat: InputImageFormat.yuv420,
        planeData: image.planes.map((plane) {
          return InputImagePlaneMetadata(bytesPerRow: plane.bytesPerRow, height: plane.height, width: plane.width);
        }).toList(),
      );

      final inputImage = InputImage.fromBytes(bytes: bytes, inputImageData: inputImageData);

      final faces = await _faceDetector.processImage(inputImage);
      if (faces.isNotEmpty) {
        _handleFaceDetection(faces.first);
      }
    } catch (e, st) {
      debugPrint('Error processing camera image: $e\n$st');
    } finally {
      _isDetecting = false;
    }
  }

  void _handleFaceDetection(Face face) {
    final left = face.leftEyeOpenProbability ?? 1.0;
    final right = face.rightEyeOpenProbability ?? 1.0;
    final isBlink = left < 0.4 && right < 0.4;

    if (isBlink) {
      _blinkTimestamps.add(DateTime.now());
      // keep only last 60s
      _blinkTimestamps.removeWhere((t) => DateTime.now().difference(t).inSeconds > 60);
      final perMinute = _blinkTimestamps.length;
      debugPrint('Blinks in last minute: $perMinute');

      if (perMinute >= 5 && perMinute <= 7) {
        _setDimmer(0.6, warning: false);
      } else if (perMinute > 12) {
        _setDimmer(0.85, warning: true);
      } else {
        _setDimmer(0.0, warning: false);
      }
    }
  }

  void _setDimmer(double targetOpacity, {required bool warning}) {
    _restoreTimer?.cancel();
    setState(() {
      _dimmerOpacity = targetOpacity;
      _showWarning = warning;
    });
    // auto restore after 30s if no further triggers
    _restoreTimer = Timer(const Duration(seconds: 30), () {
      setState(() {
        _dimmerOpacity = 0.0;
        _showWarning = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_controller == null || !_controller!.value.isInitialized) {
      return const MaterialApp(home: Scaffold(body: Center(child: CircularProgressIndicator())));
    }
    return MaterialApp(
      home: Stack(
        children: [
          CameraPreview(_controller!),
          // Dimmer Overlay (simulate brightness reduction)
          IgnorePointer(
            ignoring: true,
            child: AnimatedOpacity(
              opacity: _dimmerOpacity,
              duration: const Duration(milliseconds: 300),
              child: Container(color: Colors.black),
            ),
          ),
          // Warning overlay
          if (_showWarning)
            Positioned.fill(
              child: Container(
                color: Colors.black.withOpacity(0.6),
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    Icon(Icons.warning, color: Colors.yellow, size: 96),
                    SizedBox(height: 16),
                    Text(
                      'Too many blinks detected!\nTake a break and rest your eyes.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontSize: 20),
                    ),
                  ],
                ),
              ),
            ),
          // small debug widget
          Positioned(
            top: 36,
            left: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
              child: Text('Blinks/min: ${_blinkTimestamps.length}', style: const TextStyle(color: Colors.white)),
            ),
          ),
        ],
      ),
    );
  }
}
