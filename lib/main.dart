// main.dart - UPDATED VERSION WITH IMPROVED BROWSER LAUNCH
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:universal_html/html.dart' as html;
import 'package:url_launcher/url_launcher.dart';
import 'package:url_strategy/url_strategy.dart'; // Add this package

const String apiBase = "http://192.168.1.228:5001/api";

void main() {
  setPathUrlStrategy(); // Remove # from URLs in web
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VeriFayda 2.0 eSignet Integration',
      theme: ThemeData(primarySwatch: Colors.blue, useMaterial3: true),
      home: const EsignetAuthScreen(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class UserInfo {
  final Map<String, dynamic> data;
  UserInfo(this.data);
}

class IdTokenData {
  final Map<String, dynamic> payload;
  IdTokenData(this.payload);
}

class AuthState {
  final UserInfo? userInfo;
  final IdTokenData? idTokenData;
  final bool loading;
  final String? error;
  final bool hasAuthUrl;

  const AuthState({
    this.userInfo,
    this.idTokenData,
    this.loading = false,
    this.error,
    this.hasAuthUrl = false,
  });

  AuthState copyWith({
    UserInfo? userInfo,
    IdTokenData? idTokenData,
    bool? loading,
    String? error,
    bool? hasAuthUrl,
  }) {
    return AuthState(
      userInfo: userInfo ?? this.userInfo,
      idTokenData: idTokenData ?? this.idTokenData,
      loading: loading ?? this.loading,
      error: error ?? this.error,
      hasAuthUrl: hasAuthUrl ?? this.hasAuthUrl,
    );
  }
}

class AuthNotifier extends ChangeNotifier {
  AuthState _state = const AuthState();
  String? _storedAuthUrl;
  String? _storedState;

  AuthState get state => _state;

  String? get storedAuthUrl => _storedAuthUrl;
  String? get storedState => _storedState;

  Future<void> handleCallback() async {
    if (!kIsWeb) return; // Mobile safe

    final uri = Uri.base;
    final code = uri.queryParameters['code'];
    final stateParam = uri.queryParameters['state'];
    final errorParam = uri.queryParameters['error'];

    if (errorParam != null) {
      _state = _state.copyWith(error: 'Authorization failed: $errorParam');
      notifyListeners();
      _cleanUrl();
      return;
    }

    if (code != null && stateParam != null) {
      _state = _state.copyWith(loading: true);
      notifyListeners();

      try {
        final tokenResponse = await _post('/auth/token', {
          'code': code,
          'state': stateParam,
        });

        final Map<String, dynamic> tokenData = jsonDecode(tokenResponse.body);
        final String accessToken = tokenData['access_token'];
        final String idToken = tokenData['id_token'];

        final userResponse = await _post('/auth/userinfo', {
          'accessToken': accessToken,
          'idToken': idToken,
        });
        final Map<String, dynamic> userData = jsonDecode(userResponse.body);
        final userInfo = UserInfo(userData);

        IdTokenData? idTokenData;
        if (idToken.isNotEmpty) {
          final idTokenResp = await _post('/auth/decode-id-token', {
            'idToken': idToken,
          });
          final Map<String, dynamic> idData = jsonDecode(idTokenResp.body);
          idTokenData = IdTokenData(idData['payload']);
        }

        _state = _state.copyWith(
          userInfo: userInfo,
          idTokenData: idTokenData,
          loading: false,
          error: null,
        );
      } catch (e) {
        _state = _state.copyWith(loading: false, error: e.toString());
      }
      notifyListeners();
      _cleanUrl();
    }
  }

  Future<void> initiateLogin() async {
    try {
      _state = _state.copyWith(loading: true, error: null);
      notifyListeners();

      print('🔄 initiateLogin - calling $apiBase/auth/initiate');
      final response = await http
          .get(Uri.parse('$apiBase/auth/initiate'))
          .timeout(const Duration(seconds: 10));
      print('✅ Response status: ${response.statusCode}');

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        print('🔑 Got authUrl: ${data['authUrl']}');

        _storedAuthUrl = data['authUrl'];
        _storedState = data['state'];

        if (kIsWeb) {
          // WEB: Auto redirect
          html.window.sessionStorage['oauth_state'] = data['state'];
          html.window.location!.href = data['authUrl'];
        } else {
          // MOBILE: Show open button with improved handling
          _state = _state.copyWith(loading: false, hasAuthUrl: true);
        }
        notifyListeners();
      } else {
        throw Exception('Failed to initiate login: ${response.statusCode}');
      }
    } catch (e) {
      print('❌ Error: $e');
      _state = _state.copyWith(loading: false, error: 'Login failed: $e');
      notifyListeners();
    }
  }

  Future<void> openAuthUrl() async {
    if (_storedAuthUrl != null) {
      final uri = Uri.parse(_storedAuthUrl!);

      try {
        // Try different launch modes
        final launched = await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
          webOnlyWindowName: '_blank',
        );

        if (!launched) {
          // Fallback: try in-app browser
          final launchedInApp = await launchUrl(
            uri,
            mode: LaunchMode.inAppWebView,
            webViewConfiguration: const WebViewConfiguration(
              enableJavaScript: true,
              enableDomStorage: true,
            ),
          );

          if (!launchedInApp) {
            // Last resort: show URL for manual copy
            _state = _state.copyWith(
              error:
                  'Could not open browser. Please manually open: $_storedAuthUrl',
            );
            notifyListeners();
          }
        }
      } catch (e) {
        print('🚨 Error launching URL: $e');
        _state = _state.copyWith(error: 'Browser error: ${e.toString()}');
        notifyListeners();
      }
    } else {
      _state = _state.copyWith(error: 'No authentication URL available');
      notifyListeners();
    }
  }

  void clearAuthUrl() {
    _storedAuthUrl = null;
    _storedState = null;
    _state = _state.copyWith(hasAuthUrl: false, error: null);
    notifyListeners();
  }

  void logout() {
    _state = const AuthState();
    _storedAuthUrl = null;
    _storedState = null;
    if (kIsWeb) {
      // html.window.sessionStorage.removeItem('oauth_state');
    }
    notifyListeners();
  }

  void dismissError() {
    _state = _state.copyWith(error: null);
    notifyListeners();
  }

  void _cleanUrl() {
    if (kIsWeb) {
      html.window.history!.replaceState({}, '', Uri.base.path);
    }
  }

  static Future<http.Response> _post(
    String endpoint,
    Map<String, String> body,
  ) async {
    final response = await http
        .post(
          Uri.parse('$apiBase$endpoint'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 10));

    if (response.statusCode != 200) {
      throw http.ClientException(
        'HTTP ${response.statusCode}: ${response.body}',
      );
    }
    return response;
  }
}

class EsignetAuthScreen extends StatefulWidget {
  const EsignetAuthScreen({super.key});

  @override
  State<EsignetAuthScreen> createState() => _EsignetAuthScreenState();
}

class _EsignetAuthScreenState extends State<EsignetAuthScreen> {
  late final AuthNotifier _authNotifier;

  @override
  void initState() {
    super.initState();
    _authNotifier = AuthNotifier();
    if (kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _authNotifier.handleCallback();
      });
    }
  }

  Widget _renderUserField(dynamic field) {
    if (field is Map<String, dynamic>) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: field.entries
            .map(
              (entry) => Padding(
                padding: const EdgeInsets.only(bottom: 4.0),
                child: Text(
                  '${entry.key}: ${entry.value}',
                  style: const TextStyle(fontSize: 14),
                ),
              ),
            )
            .toList(),
      );
    }
    return Text(field.toString());
  }

  Widget _buildAuthUrlSection(AuthNotifier notifier) {
    return Card(
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            const Icon(Icons.open_in_browser, size: 64, color: Colors.blue),
            const SizedBox(height: 20),
            const Text(
              'Login in Browser',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            const Text(
              'Tap button to open eSignet login in your browser',
              style: TextStyle(fontSize: 16),
            ),

            // Show the URL for manual copy if needed
            if (notifier.storedAuthUrl != null) ...[
              const SizedBox(height: 20),
              const Text(
                'Manual URL (copy if needed):',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SelectableText(
                  notifier.storedAuthUrl!,
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ),
            ],

            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: notifier.openAuthUrl,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                ),
                icon: const Icon(Icons.launch, color: Colors.white),
                label: const Text(
                  'Open in Browser',
                  style: TextStyle(
                    fontSize: 18,
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: notifier.clearAuthUrl,
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ChangeNotifierProvider<AuthNotifier>.value(
        value: _authNotifier,
        child: Consumer<AuthNotifier>(
          builder: (context, notifier, child) {
            final state = notifier.state;

            return Padding(
              padding: const EdgeInsets.all(24.0),
              child: Center(
                child: SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'VeriFayda 2.0 eSignet Integration',
                          style: Theme.of(context).textTheme.headlineLarge
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 32),

                        if (state.loading)
                          const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              CircularProgressIndicator(),
                              SizedBox(height: 24),
                              Text(
                                'Authenticating with eSignet...',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              SizedBox(height: 8),
                              Text('Please wait while we process your login.'),
                            ],
                          )
                        else ...[
                          if (state.error != null) ...[
                            Card(
                              color: Colors.red.shade50,
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  children: [
                                    const Icon(
                                      Icons.error_outline,
                                      color: Colors.red,
                                      size: 48,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      state.error!,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        color: Colors.red,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 16),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        ElevatedButton.icon(
                                          onPressed: notifier.dismissError,
                                          icon: const Icon(Icons.close),
                                          label: const Text('Dismiss'),
                                        ),
                                        if (state.error!.contains('http') &&
                                            state.error!.contains('://')) ...[
                                          const SizedBox(width: 12),
                                          ElevatedButton.icon(
                                            onPressed: () {
                                              // Extract URL from error message
                                              final matches = RegExp(
                                                r'(https?://[^\s]+)',
                                              ).allMatches(state.error!);
                                              if (matches.isNotEmpty) {
                                                final url = matches.first.group(
                                                  0,
                                                );
                                                Clipboard.setData(
                                                  ClipboardData(text: url!),
                                                );
                                                ScaffoldMessenger.of(
                                                  context,
                                                ).showSnackBar(
                                                  const SnackBar(
                                                    content: Text(
                                                      'URL copied to clipboard!',
                                                    ),
                                                  ),
                                                );
                                              }
                                            },
                                            icon: const Icon(Icons.copy),
                                            label: const Text('Copy URL'),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 24),
                          ],

                          if (state.hasAuthUrl && !kIsWeb) ...[
                            _buildAuthUrlSection(notifier),
                            const SizedBox(height: 24),
                          ],

                          if (state.userInfo != null) ...[
                            Card(
                              elevation: 4,
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const Icon(
                                          Icons.verified,
                                          color: Colors.green,
                                          size: 36,
                                        ),
                                        const SizedBox(width: 12),
                                        const Text(
                                          'Authentication Successful! 🎉',
                                          style: TextStyle(
                                            fontSize: 26,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 28),
                                    const Text(
                                      'User Information',
                                      style: TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 20),
                                    ...state.userInfo!.data.entries.map(
                                      (entry) => Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 16,
                                        ),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Container(
                                              width: 140,
                                              child: Text(
                                                '${entry.key}:',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 15,
                                                ),
                                              ),
                                            ),
                                            Expanded(
                                              child: _renderUserField(
                                                entry.value,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (state.idTokenData != null) ...[
                                      const SizedBox(height: 28),
                                      const Text(
                                        'ID Token Claims',
                                        style: TextStyle(
                                          fontSize: 22,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Container(
                                        width: double.infinity,
                                        constraints: const BoxConstraints(
                                          maxHeight: 300,
                                        ),
                                        padding: const EdgeInsets.all(16),
                                        decoration: BoxDecoration(
                                          color: Colors.grey.shade100,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: SingleChildScrollView(
                                          child: SelectableText(
                                            JsonEncoder.withIndent(
                                              '  ',
                                            ).convert(
                                              state.idTokenData!.payload,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: 28),
                                    SizedBox(
                                      width: double.infinity,
                                      child: ElevatedButton.icon(
                                        onPressed: notifier.logout,
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Colors.red,
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 16,
                                          ),
                                        ),
                                        icon: const Icon(
                                          Icons.logout,
                                          color: Colors.white,
                                        ),
                                        label: const Text(
                                          'Logout',
                                          style: TextStyle(
                                            fontSize: 16,
                                            color: Colors.white,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ] else if (!state.hasAuthUrl && !state.loading) ...[
                            Card(
                              elevation: 4,
                              child: Padding(
                                padding: const EdgeInsets.all(40),
                                child: Column(
                                  children: [
                                    const Icon(
                                      Icons.account_circle,
                                      size: 80,
                                      color: Colors.blue,
                                    ),
                                    const SizedBox(height: 24),
                                    const Text(
                                      'Welcome to eSignet Demo',
                                      style: TextStyle(
                                        fontSize: 28,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    const Text(
                                      'Authenticate securely using VeriFayda 2.0 eSignet',
                                      style: TextStyle(
                                        fontSize: 18,
                                        color: Colors.grey,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 40),
                                    SizedBox(
                                      width: double.infinity,
                                      child: ElevatedButton.icon(
                                        onPressed: notifier.initiateLogin,
                                        style: ElevatedButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 20,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                        ),
                                        icon: const Icon(Icons.login, size: 24),
                                        label: const Text(
                                          'Login with eSignet',
                                          style: TextStyle(
                                            fontSize: 20,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
