import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const _storage = FlutterSecureStorage(
  aOptions: AndroidOptions(encryptedSharedPreferences: true),
);
const _skKey = 'ulendo_nsec';
const _pubKey = 'ulendo_pubkey';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Color(0xFF09090b),
    statusBarIconBrightness: Brightness.light,
  ));
  runApp(const UlendoApp());
}

class UlendoApp extends StatelessWidget {
  const UlendoApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ulendo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFF7931A),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const SplashScreen(),
    );
  }
}

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _initAndNavigate();
  }

  Future<void> _initAndNavigate() async {
    await [
      Permission.camera,
      Permission.microphone,
      Permission.notification,
      Permission.location,
    ].request();
    await Future.delayed(const Duration(milliseconds: 1500));
    if (mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const UlendoWebView()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Color(0xFF09090b),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('Ulendo',
              style: TextStyle(
                fontSize: 52,
                fontWeight: FontWeight.w900,
                color: Color(0xFFF7931A),
                letterSpacing: -2,
              )),
            SizedBox(height: 8),
            Text('Bitcoin-native super app',
              style: TextStyle(fontSize: 14, color: Color(0xFF71717a))),
            SizedBox(height: 64),
            SizedBox(
              width: 24, height: 24,
              child: CircularProgressIndicator(
                color: Color(0xFFF7931A), strokeWidth: 2),
            ),
          ],
        ),
      ),
    );
  }
}

class UlendoWebView extends StatefulWidget {
  const UlendoWebView({super.key});
  @override
  State<UlendoWebView> createState() => _UlendoWebViewState();
}

class _UlendoWebViewState extends State<UlendoWebView> {
  late final WebViewController _controller;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _setupWebView();
  }

  void _setupWebView() {
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF09090b))
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) => setState(() => _isLoading = true),
        onPageFinished: (url) async {
          setState(() => _isLoading = false);
          await Future.delayed(const Duration(milliseconds: 800));
          await _injectStoredIdentity();
        },
        onWebResourceError: (e) => debugPrint('WebView error: ${e.description}'),
      ))
      ..addJavaScriptChannel('FlutterBridge', onMessageReceived: _onBridgeMessage)
      ..setUserAgent('Mozilla/5.0 (Linux; Android 12; Nokia C31) UlendoApp/1.0 Mobile Safari/537.36')
      ..loadRequest(Uri.parse('https://ulendo-malawi.vercel.app'));

    if (_controller.platform is AndroidWebViewController) {
      final android = _controller.platform as AndroidWebViewController;
      AndroidWebViewController.enableDebugging(true);
      android.setMediaPlaybackRequiresUserGesture(false);
      android.setGeolocationPermissionsPromptCallbacks(
        onShowPrompt: (r) async =>
          GeolocationPermissionsResponse(allow: true, retain: true),
        onHidePrompt: () {},
      );
      android.setOnPlatformPermissionRequest((r) async => await r.grant());
    }
  }

  // Called by web app to save identity securely
  Future<void> _onBridgeMessage(JavaScriptMessage message) async {
    try {
      final parts = message.message.split('|');
      if (parts.length < 2) return;
      final cmd = parts[0];

      if (cmd == 'SAVE_SK') {
        // Web sends: SAVE_SK|<secretKeyHex>|<pubkey>
        final sk = parts[1];
        final pub = parts.length > 2 ? parts[2] : '';
        await _storage.write(key: _skKey, value: sk);
        if (pub.isNotEmpty) await _storage.write(key: _pubKey, value: pub);
        debugPrint('[Bridge] SK saved to Android Keystore');
      } else if (cmd == 'CLEAR_SK') {
        await _storage.delete(key: _skKey);
        await _storage.delete(key: _pubKey);
        debugPrint('[Bridge] SK cleared from Android Keystore');
      }
    } catch (e) {
      debugPrint('[Bridge] Error: $e');
    }
  }

  // Inject stored identity into web app after page load
  Future<void> _injectStoredIdentity() async {
    try {
      final sk = await _storage.read(key: _skKey);
      final pub = await _storage.read(key: _pubKey);
      if (sk == null || sk.isEmpty) return;

      debugPrint('[Bridge] Injecting stored identity for pubkey: ${pub?.substring(0, 8)}...');

      // Inject into sessionStorage so the web app finds it normally
      await _controller.runJavaScript('''
        (function() {
          try {
            sessionStorage.setItem("ulendo_sk", "$sk");
            window._ulendoMobileInjected = true;
            // Trigger identity restore if app is already loaded
            if (window._ulendoRestoreIdentity) {
              window._ulendoRestoreIdentity("$sk");
            }
            console.log("[UlendoMobile] Identity injected from Android Keystore");
          } catch(e) {
            console.error("[UlendoMobile] Injection failed:", e);
          }
        })();
      ''');
    } catch (e) {
      debugPrint('[Bridge] Inject error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) async {
        if (didPop) return;
        if (await _controller.canGoBack()) {
          await _controller.goBack();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF09090b),
        body: SafeArea(
          child: Stack(
            children: [
              WebViewWidget(controller: _controller),
              if (_isLoading)
                Container(
                  color: const Color(0xFF09090b),
                  child: const Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text('Ulendo',
                          style: TextStyle(
                            fontSize: 40,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFFF7931A),
                            letterSpacing: -1,
                          )),
                        SizedBox(height: 24),
                        SizedBox(
                          width: 24, height: 24,
                          child: CircularProgressIndicator(
                            color: Color(0xFFF7931A), strokeWidth: 2),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
