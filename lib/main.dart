import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:home_widget/home_widget.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pedometer/pedometer.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'ad_helper.dart';
import 'notification_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) { await MobileAds.instance.initialize(); await NotificationService.init(); }
  runApp(const HealthApp());
}

class HealthApp extends StatelessWidget {
  const HealthApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Your Health Buddy',
      theme: ThemeData(colorSchemeSeed: const Color(0xFF0D9488), scaffoldBackgroundColor: const Color(0xFFF3F7F6), useMaterial3: true, appBarTheme: const AppBarTheme(backgroundColor: Color(0xFF0F766E), foregroundColor: Colors.white, elevation: 0), navigationBarTheme: NavigationBarThemeData(backgroundColor: Colors.white, indicatorColor: const Color(0xFFCCFBF1), labelTextStyle: WidgetStateProperty.all(const TextStyle(fontSize: 11, fontWeight: FontWeight.w600))), inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: Colors.white, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: Colors.grey.shade300)), enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: Colors.grey.shade300)))),
      home: const SplashRouter(),
    );
  }
}

class AppShareHelper {
  static void shareOnWhatsApp([String? customText]) {
    const playStoreUrl = 'https://google.com';
    final message = customText ??
        '🌿 *Your Health Buddy* 🥗\n\n'
        'Track calories, steps, water intake, scan meal photos & barcodes, and get AI diet plans!\n\n'
        '📲 Download now:\n$playStoreUrl';
    Share.share(message, subject: 'Your Health Buddy');
  }
}

class HomeWidgetSync {
  static Future<void> update({
    required int steps,
    required int burnedKcal,
    required int eatenKcal,
    required int waterMl,
  }) async {
    try {
      await HomeWidget.saveWidgetData<String>(
          'widget_stats', 'Steps: $steps | Burned: $burnedKcal kcal');
      await HomeWidget.saveWidgetData<String>(
          'widget_balance', 'Eaten: $eatenKcal kcal | Water: $waterMl ml');
      await HomeWidget.updateWidget(androidName: 'HealthHomeWidget');
    } catch (_) {}
  }
}

class UserStorage {
  static Future<String?> getActiveMobile() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('active_mobile');
  }

  static Future<void> setActiveMobile(String? mobile) async {
    final prefs = await SharedPreferences.getInstance();
    if (mobile == null) {
      await prefs.remove('active_mobile');
    } else {
      await prefs.setString('active_mobile', mobile);
    }
  }

  static Future<Map<String, dynamic>?> loadUser(String mobile) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('user_$mobile');
    if (raw == null) return null;
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  static Future<void> saveUser(String mobile, Map<String, dynamic> data) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('user_$mobile', jsonEncode(data));
    await prefs.setString('active_mobile', mobile);
  }
}
class BarcodeNutritionService {
  static Future<Map<String, dynamic>> fetchProduct(String barcode) async {
    try {
      final url = Uri.parse(
          'https://openfoodfacts.org');
      final res = await http.get(url);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['status'] == 1 && data['product'] != null) {
          final p = data['product'];
          final n = p['nutriments'] ?? {};
          final name = (p['product_name'] ?? 'Packaged Food ($barcode)').toString();
          final kcal = ((n['energy-kcal_100g'] ?? n['energy-kcal'] ?? 150) as num).round();
          final protein = ((n['proteins_100g'] ?? 4) as num).round();
          final fat = ((n['fat_100g'] ?? 5) as num).round();
          final carbs = ((n['carbohydrates_100g'] ?? 20) as num).round();
          return {
            'ok': true,
            'data': {
              'name': '$name (per 100g)',
              'kcal': kcal,
              'protein': protein,
              'fat': fat,
              'carbs': carbs,
              'status': 'BARCODE VERIFIED ✅',
              'tip': 'Scanned barcode $barcode. Adjust portion if eating more or less than 100g.'
            }
          };
        }
      }
      return {'ok': false, 'error': 'Product not found for barcode $barcode.'};
    } catch (e) {
      return {'ok': false, 'error': 'Barcode lookup error: $e'};
    }
  }
}

class GeminiService {
  static const String _proxyUrl = 'https://health-ai-proxy.ratnaraju-p288.workers.dev/';

  static String _extractText(String body) {
    final decoded = jsonDecode(body) as Map<String, dynamic>;
    final candidates = decoded['candidates'] as List<dynamic>;
    final first = candidates.first as Map<String, dynamic>;
    final content = first['content'] as Map<String, dynamic>;
    final parts = content['parts'] as List<dynamic>;
    final firstPart = parts.first as Map<String, dynamic>;
    return firstPart['text'].toString();
  }

  static Future<Map<String, dynamic>> analyzeMeal({
    required String foodText,
    File? imageFile,
    required double bmi,
    required String goal,
    required String diet,
    String conditions = 'None', String eatenToday = 'None', int kcalEaten = 0, String previousPlan = '',
  }) async {
    final uri = Uri.parse(_proxyUrl);
    final parts = <Map<String, dynamic>>[];

    if (imageFile != null && await imageFile.exists()) {
      final bytes = await imageFile.readAsBytes();
      parts.add({
        'inlineData': {'mimeType': 'image/jpeg', 'data': base64Encode(bytes)}
      });
    }

    final prompt =
        'Identify this food/meal accurately (if an image is provided, identify the exact food items on the plate; user note: "$foodText"). '
        'Estimate realistic nutrition for the visible portion. User BMI is ${bmi.toStringAsFixed(1)}, goal is "$goal", diet is "$diet". '
        'Respond ONLY with raw valid JSON (no markdown) using exact keys: '
        '{"name":"Dish Name & Portion","kcal":450,"protein":18,"fat":14,"carbs":60,"status":"GOOD / MODERATE / REDUCE PORTION","tip":"1 short personalized sentence based on BMI and goal"}';
    parts.add({'text': prompt});

    try {
      final res = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'contents': [
            {'parts': parts}
          ],
          'generationConfig': {'responseMimeType': 'application/json'}
        }),
      );
      if (res.statusCode == 200) {
        String text = _extractText(res.body)
            .replaceAll('```json', '')
            .replaceAll('```', '')
            .trim();
        return {'ok': true, 'data': jsonDecode(text) as Map<String, dynamic>};
      } else {
        return {'ok': false, 'error': 'Server error (${res.statusCode})'};
      }
    } catch (e) {
      return {'ok': false, 'error': 'Network error: $e'};
    }
  }
  static Future<Map<String, String>?> generateDailyTip({
    required double bmi,
    required String goal,
    required String diet,
    String conditions = 'None', String eatenToday = 'None', int kcalEaten = 0, String previousPlan = '',
    required double currW,
    required double targW,
    required int todayKcal,
    required int todayProtein,
  }) async {
    final uri = Uri.parse(_proxyUrl);
    final prompt =
        'You are an expert nutrition coach. Give 1 fresh, practical daily health/diet tip for a user with BMI ${bmi.toStringAsFixed(1)}, '
        'current weight $currW kg, target weight $targW kg, goal "$goal", diet "$diet", who has eaten $todayKcal kcal and ${todayProtein}g protein today. '
        'Random seed: ${DateTime.now().millisecondsSinceEpoch}. '
        'Respond ONLY with raw valid JSON: {"title":"Short Catchy Title with 1 Emoji","body":"2 short practical sentences."}';

    try {
      final res = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'contents': [
            {
              'parts': [
                {'text': prompt}
              ]
            }
          ],
          'generationConfig': {'responseMimeType': 'application/json'}
        }),
      );
      if (res.statusCode == 200) {
        String text = _extractText(res.body)
            .replaceAll('```json', '')
            .replaceAll('```', '')
            .trim();
        final map = jsonDecode(text) as Map<String, dynamic>;
        return {'title': '${map['title']}', 'body': '${map['body']}'};
      }
    } catch (_) {}
    return null;
  }

  static Future<Map<String, dynamic>> generateMealPlan({
    required double heightCm,
    required double currW,
    required double targW,
    required double bmi,
    required String age,
    required String goal,
    required String diet,
    String conditions = 'None', String eatenToday = 'None', int kcalEaten = 0, String previousPlan = '',
  }) async {
    final uri = Uri.parse(_proxyUrl);
    final prompt =
        'Create a 1-day practical Indian-friendly meal recommendation plan tailored for a person with: '
        'Age: $age yrs, Height: ${heightCm.toStringAsFixed(0)} cm, Current Weight: $currW kg, Target Weight: $targW kg, '
        'BMI: ${bmi.toStringAsFixed(1)}, Goal: $goal, Diet: $diet, Health Conditions: $conditions. Tailor safely for conditions. Today: ${DateTime.now().toString().substring(0, 10)} (Seed: ${DateTime.now().millisecondsSinceEpoch}). Already eaten today: $eatenToday ($kcalEaten kcal). Rebalance remaining meals based on what was eaten (if breakfast/lunch was heavy, make snack and dinner lighter). Include a healthy alternative for EACH meal in brackets e.g. (Alt: ...). Avoid repeating previous plan: $previousPlan.'
        'Respond ONLY with raw valid JSON using exact keys: '
        '{"targetKcal":1800,"breakfast":"Meal & portion (~400 kcal)","lunch":"Meal & portion (~550 kcal)","snack":"Healthy snack (~200 kcal)","dinner":"Light meal & portion (~450 kcal)","note":"1 short tip explaining why this suits their height, weight & goal"}';

    try {
      final res = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'contents': [
            {
              'parts': [
                {'text': prompt}
              ]
            }
          ],
          'generationConfig': {'responseMimeType': 'application/json'}
        }),
      );
      if (res.statusCode == 200) {
        String text = _extractText(res.body)
            .replaceAll('```json', '')
            .replaceAll('```', '')
            .trim();
        return {'ok': true, 'data': jsonDecode(text) as Map<String, dynamic>};
      } else {
        return {'ok': false, 'error': 'Server error (${res.statusCode})'};
      }
    } catch (e) {
      return {'ok': false, 'error': 'Network error: $e'};
    }
  }

  static Future<String> generateWeeklyReport({
    required Map<String, dynamic> userData,
    required int totalMeals7d,
    required int avgKcal7d,
    required int totalSteps7d,
    required int avgWater7d,
    required int streakDays,
  }) async {
    final uri = Uri.parse(_proxyUrl);
    final prompt =
        'Generate an encouraging 7-Day AI Health Report for ${userData['name']} (Goal: ${userData['goal']}, Diet: ${userData['diet']}, Weight: ${userData['currW']} kg). '
        'Last 7 days stats: $totalMeals7d meals logged, ~$avgKcal7d avg daily kcal, $totalSteps7d total steps, ~$avgWater7d ml avg daily water, $streakDays-day active streak. '
        'Write 3 short bullet points: 1) Biggest win, 2) Nutrition/Activity balance insight, 3) Next week action focus. Keep it under 90 words.';
    try {
      final res = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'contents': [
            {
              'parts': [
                {'text': prompt}
              ]
            }
          ]
        }),
      );
      if (res.statusCode == 200) {
        return _extractText(res.body).trim();
      }
    } catch (_) {}
    return '• Great consistency keeping a $streakDays-day streak!\n• You logged $totalMeals7d meals (~$avgKcal7d kcal/day) and walked $totalSteps7d steps.\n• Focus next week on hitting your daily water and step goals consistently.';
  }

  static Future<String> chatHealth({
    required List<Map<String, String>> history,
    required String userMessage,
    required Map<String, dynamic> userData,
    required double bmi,
  }) async {
    final uri = Uri.parse(_proxyUrl);
    final systemContext =
        'You are a caring, knowledgeable AI Health & Nutrition Assistant inside the Your Health Buddy app. '
        'User profile: Name ${userData['name']}, Age ${userData['age']}, Height ${userData['heightCm']} cm, '
        'Weight ${userData['currW']} kg, BMI ${bmi.toStringAsFixed(1)}, Goal ${userData['goal']}, Diet ${userData['diet']}. '
        'Discuss health conditions, lifestyle habits, symptoms, and diet clearly in 3-5 concise, supportive sentences with bullet points where helpful. '
        'Always include a brief reminder to consult a qualified doctor for medical diagnosis or prescriptions.';

    final contents = <Map<String, dynamic>>[
      {
        'role': 'user',
        'parts': [
          {'text': systemContext}
        ]
      },
      {
        'role': 'model',
        'parts': [
          {
            'text':
                'Understood. I will give clear, personalized health and nutrition guidance tailored to your profile.'
          }
        ]
      },
    ];

    for (final msg in history.take(10)) {
      contents.add({
        'role': msg['role'] == 'user' ? 'user' : 'model',
        'parts': [
          {'text': msg['text'] ?? ''}
        ]
      });
    }
    contents.add({
      'role': 'user',
      'parts': [
        {'text': userMessage}
      ]
    });

    try {
      final res = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'contents': contents}),
      );
      if (res.statusCode == 200) {
        return _extractText(res.body).trim();
      } else {
        return 'Sorry, AI server returned error ${res.statusCode}. Please try again.';
      }
    } catch (e) {
      return 'Connection failed. Please check your internet and try again.';
    }
  }
}
class SplashRouter extends StatefulWidget {
  const SplashRouter({super.key});
  @override
  State<SplashRouter> createState() => _SplashRouterState();
}

class _SplashRouterState extends State<SplashRouter> {
  @override
  void initState() {
    super.initState();
    _checkSession();
  }

  Future<void> _checkSession() async {
    final mobile = await UserStorage.getActiveMobile();
    if (!mounted) return;
    if (mobile != null) {
      final data = await UserStorage.loadUser(mobile);
      if (data != null && mounted) {
        Navigator.pushReplacement(
            context, MaterialPageRoute(builder: (_) => MainScreen(userData: data)));
        return;
      }
    }
    Navigator.pushReplacement(
        context, MaterialPageRoute(builder: (_) => const LandingPage()));
  }

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}

class LandingPage extends StatelessWidget {
  const LandingPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
            gradient: LinearGradient(
                colors: [Colors.teal.shade800, Colors.teal.shade400],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter)),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          const Icon(Icons.health_and_safety, size: 90, color: Colors.white),
          const SizedBox(height: 20),
          const Text('Your Health Buddy',
              style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: Colors.white)),
          const SizedBox(height: 12),
          const Text(
              'Snap meal photos & scan barcodes, track steps & water, earn health streaks, and get AI diet coaching.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: Colors.white70)),
          const SizedBox(height: 36),
          ElevatedButton.icon(
            onPressed: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => const AuthPage())),
            icon: const Icon(Icons.arrow_forward),
            label: const Text('Login / Register with Mobile'),
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.teal.shade900,
                padding:
                    const EdgeInsets.symmetric(horizontal: 28, vertical: 14)),
          ),
        ]),
      ),
    );
  }
}

class BarcodeScannerPage extends StatefulWidget {
  const BarcodeScannerPage({super.key});
  @override
  State<BarcodeScannerPage> createState() => _BarcodeScannerPageState();
}

class _BarcodeScannerPageState extends State<BarcodeScannerPage> {
  bool _scanned = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan Food Barcode')),
      body: Stack(
        children: [
          MobileScanner(
            onDetect: (capture) {
              if (_scanned) return;
              final barcodes = capture.barcodes;
              if (barcodes.isNotEmpty && barcodes.first.rawValue != null) {
                _scanned = true;
                Navigator.pop(context, barcodes.first.rawValue);
              }
            },
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              margin: const EdgeInsets.all(24),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: Colors.black87, borderRadius: BorderRadius.circular(10)),
              child: const Text(
                'Point camera at any packaged food barcode',
                style: TextStyle(color: Colors.white, fontSize: 14),
              ),
            ),
          )
        ],
      ),
    );
  }
}
class AuthPage extends StatefulWidget {
  const AuthPage({super.key});
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _mobileCtrl = TextEditingController(),
      _otpCtrl = TextEditingController(),
      _nameCtrl = TextEditingController();
  final _heightCtrl = TextEditingController(text: '165'),
      _weightCtrl = TextEditingController(text: '72');
  bool _isNewUser = false, _otpSent = false, _otpVerified = false, _acceptedTerms = false;
  String? _generatedOtp, _errorMsg;
  Map<String, dynamic>? _existingUser;

  String _dateKey(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  Future<void> _sendOtp() async {
    final mobile = _mobileCtrl.text.trim();
    if (!RegExp(r'^[6-9]\d{9}$').hasMatch(mobile)) {
      setState(() => _errorMsg = 'Enter a valid 10-digit Indian mobile number.');
      return;
    }
    final existing = await UserStorage.loadUser(mobile);
    final code = (100000 + (DateTime.now().millisecondsSinceEpoch % 900000)).toString();
    setState(() {
      _existingUser = existing;
      _isNewUser = existing == null;
      _generatedOtp = code;
      _otpSent = true;
      _otpVerified = false;
      _otpCtrl.clear();
      _errorMsg = null;
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('📩 Your Health Buddy OTP for +91 $mobile is: $code'),
        duration: const Duration(seconds: 10),
        backgroundColor: Colors.teal.shade800,
      ),
    );
  }

  Future<void> _verifyOtp() async {
    if (_otpCtrl.text.trim() != _generatedOtp) {
      setState(() => _errorMsg = 'Invalid OTP. Please enter the 6-digit code shown above.');
      return;
    }
    if (!_isNewUser && _existingUser != null) {
      await UserStorage.setActiveMobile(_mobileCtrl.text.trim());
      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => MainScreen(userData: _existingUser!)),
          (_) => false);
    } else {
      setState(() {
        _otpVerified = true;
        _errorMsg = null;
      });
    }
  }

  void _showTermsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Terms & Conditions'),
        content: const SingleChildScrollView(
          child: Text(
            '1. Health Disclaimer: Your Health Buddy provides general BMI, step tracking, diet recommendations, and AI health information for educational purposes and is not medical advice.\n\n'
            '2. Saved Data: Your profile, weight logs, step history, hydration logs, and daily calorie history are saved locally on your phone under your mobile number.\n\n'
            '3. AI Vision Privacy: Meal photos and chat prompts are processed securely via Google Gemini only when you request analysis.',
            style: TextStyle(fontSize: 13, height: 1.4),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ElevatedButton(
              onPressed: () {
                setState(() {
                  _acceptedTerms = true;
                  _errorMsg = null;
                });
                Navigator.pop(ctx);
              },
              child: const Text('I Accept')),
        ],
      ),
    );
  }
  Future<void> _register() async {
    if (!_otpVerified) {
      setState(() => _errorMsg = 'Please verify your mobile OTP first.');
      return;
    }
    final mobile = _mobileCtrl.text.trim(), name = _nameCtrl.text.trim();
    final h = double.tryParse(_heightCtrl.text.trim()),
        w = double.tryParse(_weightCtrl.text.trim());
    if (name.isEmpty) {
      setState(() => _errorMsg = 'Please enter your full name.');
      return;
    }
    if (h == null || h < 50 || h > 260 || w == null || w < 20 || w > 300) {
      setState(() => _errorMsg = 'Enter valid height (cm) and weight (kg).');
      return;
    }
    if (!_acceptedTerms) {
      setState(() => _errorMsg = 'Please accept the Terms & Conditions.');
      return;
    }

    final todayKey = _dateKey(DateTime.now());
    final newUserData = <String, dynamic>{
      'name': name,
      'mobile': mobile,
      'age': '28',
      'heightCm': h,
      'startW': w,
      'currW': w,
      'targW': (w - 5).clamp(40.0, 200.0),
      'goal': 'Weight Loss',
      'diet': 'Balanced',
      'weightLogs': [
        {'dateKey': todayKey, 'w': w}
      ],
      'mealLogs': [],
      'stepLogs': {todayKey: 0},
      'waterLogs': {todayKey: 0},
      'stepGoal': 10000,
      'waterGoal': (w * 35).round().clamp(1500, 4500),
      'calorieGoal': 2000,
    };
    await UserStorage.saveUser(mobile, newUserData);
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => MainScreen(userData: newUserData)),
        (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_otpVerified ? 'Complete Registration' : _otpSent ? 'Verify Mobile OTP' : 'OTP Login / Register')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Icon(_otpVerified ? Icons.person_add_alt_1 : Icons.verified_user, size: 54, color: Colors.teal),
          const SizedBox(height: 10),
          Text(_otpVerified ? 'Mobile Verified — Create Profile' : _otpSent ? (_isNewUser ? 'New Number — Verify OTP to Register' : 'Welcome Back — Verify OTP to Login') : 'Enter Mobile Number for OTP', textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 20),
          TextField(
            controller: _mobileCtrl,
            enabled: !_otpSent,
            keyboardType: TextInputType.phone,
            maxLength: 10,
            decoration: InputDecoration(
              labelText: 'Mobile Number',
              prefixText: '+91 ',
              prefixIcon: const Icon(Icons.phone),
              border: const OutlineInputBorder(),
              counterText: '',
              suffixIcon: _otpSent ? IconButton(icon: const Icon(Icons.edit), onPressed: () => setState(() { _otpSent = false; _otpVerified = false; _isNewUser = false; _generatedOtp = null; _errorMsg = null; })) : null,
            ),
          ),
          if (!_otpSent) ...[
            const SizedBox(height: 16),
            ElevatedButton.icon(onPressed: _sendOtp, icon: const Icon(Icons.sms), label: const Text('Send 6-Digit OTP'), style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14))),
          ],
          if (_otpSent && !_otpVerified) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.teal.shade50, borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.teal.shade200)),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text('OTP Code: $_generatedOtp', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.teal.shade900)),
                TextButton(onPressed: _sendOtp, child: const Text('Resend OTP')),
              ]),
            ),
            const SizedBox(height: 12),
            TextField(controller: _otpCtrl, keyboardType: TextInputType.number, maxLength: 6, decoration: const InputDecoration(labelText: 'Enter 6-Digit OTP', prefixIcon: Icon(Icons.lock_outline), border: OutlineInputBorder(), counterText: '')),
            const SizedBox(height: 14),
            ElevatedButton.icon(onPressed: _verifyOtp, icon: const Icon(Icons.check_circle_outline), label: Text(_isNewUser ? 'Verify OTP & Continue' : 'Verify OTP & Login'), style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14))),
          ],
          if (_otpVerified && _isNewUser) ...[
            const SizedBox(height: 14),
            TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'Full Name', prefixIcon: Icon(Icons.person), border: OutlineInputBorder())),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(child: TextField(controller: _heightCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Height (cm)', border: OutlineInputBorder()))),
              const SizedBox(width: 12),
              Expanded(child: TextField(controller: _weightCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Weight (kg)', border: OutlineInputBorder()))),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Checkbox(value: _acceptedTerms, activeColor: Colors.teal, onChanged: (v) => setState(() { _acceptedTerms = v ?? false; _errorMsg = null; })),
              Expanded(child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                const Text('I accept the '),
                GestureDetector(onTap: _showTermsDialog, child: const Text('Terms & Conditions', style: TextStyle(color: Colors.teal, fontWeight: FontWeight.bold, decoration: TextDecoration.underline))),
              ])),
            ]),
            const SizedBox(height: 14),
            ElevatedButton.icon(onPressed: _register, icon: const Icon(Icons.check_circle), label: const Text('Complete Registration & Open Home'), style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14))),
          ],
          if (_errorMsg != null) ...[
            const SizedBox(height: 12),
            Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.red.shade300)), child: Text(_errorMsg!, style: TextStyle(color: Colors.red.shade800, fontWeight: FontWeight.w600))),
          ],
        ]),
      ),
    );
  }
}

class MainScreen extends StatefulWidget {
  final Map<String, dynamic> userData;
  const MainScreen({super.key, required this.userData});
  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _tab = 0;
  late Map<String, dynamic> _data = Map<String, dynamic>.from(widget.userData);
  StreamSubscription<StepCount>? _stepSub;
  int? _baselineDeviceSteps;
  BannerAd? _bannerAd;
  bool _isBannerLoaded = false;

  String _dateKey(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    _data['stepLogs'] ??= <String, dynamic>{};
    _data['waterLogs'] ??= <String, dynamic>{};
    _initPedometer();
    _syncWidget();
    if (!kIsWeb) { AdHelper.loadInterstitialAd();
    _bannerAd = BannerAd(adUnitId: AdHelper.bannerAdUnitId, size: AdSize.banner, request: const AdRequest(), listener: BannerAdListener(onAdLoaded: (_) { if (mounted) setState(() => _isBannerLoaded = true); }, onAdFailedToLoad: (ad, _) => ad.dispose()))..load(); }
  }

  @override
  void dispose() {
    _stepSub?.cancel();
    _bannerAd?.dispose();
    super.dispose();
  }

  Future<void> _initPedometer() async {
    try {
      final status = await Permission.activityRecognition.request();
      if (!status.isGranted) return;
      _stepSub = Pedometer.stepCountStream.listen((StepCount event) async {
        final todayKey = _dateKey(DateTime.now());
        final stepLogs = Map<String, dynamic>.from(_data['stepLogs'] ?? {});
        final savedToday = (stepLogs[todayKey] as num?)?.toInt() ?? 0;
        _baselineDeviceSteps ??= event.steps - savedToday;
        int currentToday = event.steps - _baselineDeviceSteps!;
        if (currentToday < 0) {
          _baselineDeviceSteps = event.steps;
          currentToday = 0;
        }
        if (mounted) {
          setState(() {
            stepLogs[todayKey] = currentToday;
            _data['stepLogs'] = stepLogs;
          });
          await _persist();
        }
      }, onError: (_) {});
    } catch (_) {}
  }

  int _burnedFromSteps(int steps) {
    final w = (_data['currW'] as num?)?.toDouble() ?? 70.0;
    return (steps * w * 0.0005).round();
  }

  Future<void> _syncWidget() async {
    final todayKey = _dateKey(DateTime.now());
    final stepLogs = Map<String, dynamic>.from(_data['stepLogs'] ?? {});
    final waterLogs = Map<String, dynamic>.from(_data['waterLogs'] ?? {});
    final mealLogs = List<Map<String, dynamic>>.from(
        (_data['mealLogs'] as List).map((e) => Map<String, dynamic>.from(e)));
    final steps = (stepLogs[todayKey] as num?)?.toInt() ?? 0;
    final water = (waterLogs[todayKey] as num?)?.toInt() ?? 0;
    int eaten = 0;
    for (final m in mealLogs.where((m) => m['dateKey'] == todayKey)) {
      eaten += (m['kcal'] as num).toInt();
    }
    await HomeWidgetSync.update(
      steps: steps,
      burnedKcal: _burnedFromSteps(steps),
      eatenKcal: eaten,
      waterMl: water,
    );
  }

  Future<void> _persist() async {
    await UserStorage.saveUser(_data['mobile'], _data);
    await _syncWidget();
  }

  Future<void> _logout() async {
    await UserStorage.setActiveMobile(null);
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(context,
        MaterialPageRoute(builder: (_) => const LandingPage()), (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    final weightLogs = List<Map<String, dynamic>>.from(
        (_data['weightLogs'] as List).map((e) => Map<String, dynamic>.from(e)));
    final mealLogs = List<Map<String, dynamic>>.from(
        (_data['mealLogs'] as List).map((e) => Map<String, dynamic>.from(e)));
    final stepLogs = Map<String, dynamic>.from(_data['stepLogs'] ?? {});
    final waterLogs = Map<String, dynamic>.from(_data['waterLogs'] ?? {});

    return Scaffold(
      body: _tab <= 2
          ? HomeTab(activeSection: _tab,
              userData: _data,
              weightLogs: weightLogs,
              mealLogs: mealLogs,
              stepLogs: stepLogs,
              waterLogs: waterLogs,
              onAddWater: (int addMl) async {
                final todayKey = _dateKey(DateTime.now());
                final cur = (waterLogs[todayKey] as num?)?.toInt() ?? 0;
                setState(() {
                  waterLogs[todayKey] = (cur + addMl).clamp(0, 10000);
                  _data['waterLogs'] = waterLogs;
                });
                await _persist();
              },
              onAddStepsManual: (int addSteps) async {
                final todayKey = _dateKey(DateTime.now());
                final cur = (stepLogs[todayKey] as num?)?.toInt() ?? 0;
                setState(() {
                  stepLogs[todayKey] = (cur + addSteps).clamp(0, 100000);
                  _data['stepLogs'] = stepLogs;
                });
                await _persist();
              },
              onAddMeal: (meal) async {
                setState(() {
                  mealLogs.add(meal);
                  _data['mealLogs'] = mealLogs;
                });
                await _persist();
              },
              onLogW: (w) async {
                final todayKey = _dateKey(DateTime.now());
                setState(() {
                  _data['currW'] = w;
                  final idx =
                      weightLogs.indexWhere((e) => e['dateKey'] == todayKey);
                  if (idx != -1) {
                    weightLogs[idx]['w'] = w;
                  } else {
                    weightLogs.add({'dateKey': todayKey, 'w': w});
                  }
                  _data['weightLogs'] = weightLogs;
                });
                await _persist();
              },
              onEdit: () => setState(() => _tab = 4),
              onLogout: _logout,
            )
          : _tab == 3
              ? HealthChatTab(userData: _data, onLogout: _logout)
              : ProfileTab(
                  userData: _data,
                  weightLogs: weightLogs,
                  mealLogs: mealLogs,
                  stepLogs: stepLogs,
                  waterLogs: waterLogs,
                  onSave: (updated) async {
                    setState(() {
                      _data = updated;
                      _tab = 0;
                    });
                    await _persist();
                  },
                  onLogout: _logout),
      bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [if (_isBannerLoaded && _bannerAd != null) SizedBox(height: _bannerAd!.size.height.toDouble(), width: _bannerAd!.size.width.toDouble(), child: AdWidget(ad: _bannerAd!)), NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          const NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'), const NavigationDestination(icon: Icon(Icons.restaurant_menu_outlined), selectedIcon: Icon(Icons.restaurant_menu), label: 'Food'), const NavigationDestination(icon: Icon(Icons.fitness_center_outlined), selectedIcon: Icon(Icons.fitness_center), label: 'Workout'),
          const NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat_bubble), label: 'AI Chat'),
          const NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profile'),
        ],
      ),]),);
  }
}
class HomeTab extends StatefulWidget {
  final int activeSection; final Map<String, dynamic> userData;
  final List<Map<String, dynamic>> weightLogs, mealLogs;
  final Map<String, dynamic> stepLogs, waterLogs;
  final Future<void> Function(int) onAddWater, onAddStepsManual;
  final Future<void> Function(Map<String, dynamic>) onAddMeal;
  final Future<void> Function(double) onLogW;
  final VoidCallback onEdit, onLogout;
  const HomeTab(
    {super.key, this.activeSection = 0,
      required this.userData,
      required this.weightLogs,
      required this.mealLogs,
      required this.stepLogs,
      required this.waterLogs,
      required this.onAddWater,
      required this.onAddStepsManual,
      required this.onAddMeal,
      required this.onLogW,
      required this.onEdit,
      required this.onLogout});
  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  final _foodCtrl = TextEditingController(), _wCtrl = TextEditingController(), _durCtrl = TextEditingController(text: '30'), _customExCtrl = TextEditingController(); static const List<String> _exOptions = ['Brisk Walking', 'Running', 'Cycling', 'Yoga / Stretching', 'Gym / Weight Training', 'Swimming', 'Skipping', 'Other']; String _selectedEx = 'Brisk Walking'; String? _exTip; bool _loggingEx = false;
  final ImagePicker _picker = ImagePicker();
  late String _selectedDateKey = _dateKey(DateTime.now());
  File? _selectedImage;
  String? _identified, _status, _tip, _mealPlanError, _weeklyReport;
  int _estKcal = 0, _estProtein = 0, _estFat = 0, _estCarbs = 0;
  bool _analyzing = false, _loadingTip = false, _loadingMealPlan = false, _loadingReport = false;
  Map<String, dynamic>? _dailyMealPlan;
  Map<String, String> _aiTip = {
    'title': 'Loading AI Health Tip... ✨',
    'body': 'Fetching your personalized nutrition coaching tip from Gemini AI...'
  };

  @override
  void initState() {
    super.initState();
    _refreshAiTip();
    _fetchDailyMealPlan();
  }

  String _dateKey(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  String _friendlyDate(String key) {
    final now = DateTime.now();
    if (key == _dateKey(now)) return 'Today';
    if (key == _dateKey(now.subtract(const Duration(days: 1)))) return 'Yesterday';
    if (key == _dateKey(now.subtract(const Duration(days: 2)))) return '2 Days Ago';
    final parts = key.split('-');
    const months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${int.parse(parts[2])} ${months[int.parse(parts[1]) - 1]}';
  }

  double _calculateBmi() {
    final h = (widget.userData['heightCm'] as num).toDouble() / 100.0;
    final w = (widget.userData['currW'] as num).toDouble();
    return h <= 0 ? 0.0 : w / (h * h);
  }

  String _bmiCategory(double bmi) => bmi < 18.5
      ? 'Underweight'
      : bmi < 25.0
          ? 'Normal'
          : bmi < 30.0
              ? 'Overweight'
              : 'Obese';

  int _calculateStreak() {
    int streak = 0;
    DateTime day = DateTime.now();
    for (int i = 0; i < 60; i++) {
      final k = _dateKey(day);
      final hasMeal = widget.mealLogs.any((m) => m['dateKey'] == k);
      final steps = (widget.stepLogs[k] as num?)?.toInt() ?? 0;
      final water = (widget.waterLogs[k] as num?)?.toInt() ?? 0;
      if (hasMeal || steps > 0 || water > 0) {
        streak++;
        day = day.subtract(const Duration(days: 1));
      } else if (i == 0) {
        day = day.subtract(const Duration(days: 1));
      } else {
        break;
      }
    }
    return streak;
  }

  Future<void> _fetchWeeklyReport() async {
    setState(() => _loadingReport = true);
    int meals7 = 0, kcal7 = 0, steps7 = 0, water7 = 0;
    final now = DateTime.now();
    for (int i = 0; i < 7; i++) {
      final k = _dateKey(now.subtract(Duration(days: i)));
      final dayM = widget.mealLogs.where((m) => m['dateKey'] == k);
      meals7 += dayM.length;
      for (final m in dayM) {
        kcal7 += (m['kcal'] as num).toInt();
      }
      steps7 += (widget.stepLogs[k] as num?)?.toInt() ?? 0;
      water7 += (widget.waterLogs[k] as num?)?.toInt() ?? 0;
    }
    final report = await GeminiService.generateWeeklyReport(
      userData: widget.userData,
      totalMeals7d: meals7,
      avgKcal7d: (kcal7 / 7).round(),
      totalSteps7d: steps7,
      avgWater7d: (water7 / 7).round(),
      streakDays: _calculateStreak(),
    );
    if (!mounted) return;
    setState(() {
      _loadingReport = false;
      _weeklyReport = report;
    });
  }

  Future<void> _scanBarcode() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (code == null || code.isEmpty || !mounted) return;
    setState(() {
      _analyzing = true;
      _status = null;
    });
    final res = await BarcodeNutritionService.fetchProduct(code);
    if (!mounted) return;
    setState(() {
      _analyzing = false;
      if (res['ok'] == true) {
        final d = res['data'] as Map<String, dynamic>;
        _identified = '${d['name']}';
        _estKcal = (d['kcal'] as num).toInt();
        _estProtein = (d['protein'] as num).toInt();
        _estFat = (d['fat'] as num).toInt();
        _estCarbs = (d['carbs'] as num).toInt();
        _status = '${d['status']}';
        _tip = '${d['tip']}';
      } else {
        _identified = 'Barcode $code';
        _status = 'NOT FOUND ⚠️';
        _tip = '${res['error']}';
      }
    });
  }
  Future<void> _fetchDailyMealPlan() async {
    setState(() {
      _loadingMealPlan = true;
      _mealPlanError = null;
    });
    final res = await GeminiService.generateMealPlan(
      heightCm: (widget.userData['heightCm'] as num).toDouble(),
      currW: (widget.userData['currW'] as num).toDouble(),
      targW: (widget.userData['targW'] as num).toDouble(),
      bmi: _calculateBmi(),
      age: '${widget.userData['age']}',
      goal: widget.userData['goal'],
      diet: widget.userData['diet'],
      conditions: '',
    );
    if (!mounted) return;
    setState(() {
      _loadingMealPlan = false;
      if (res['ok'] == true) {
        _dailyMealPlan = res['data'] as Map<String, dynamic>;
      } else {
        _mealPlanError = '${res['error']}';
      }
    });
  }

  Future<void> _refreshAiTip() async {
    setState(() => _loadingTip = true);
    final bmi = _calculateBmi();
    final todayKey = _dateKey(DateTime.now());
    int todayKcal = 0, todayProtein = 0;
    for (final m in widget.mealLogs.where((m) => m['dateKey'] == todayKey)) {
      todayKcal += (m['kcal'] as num).toInt();
      todayProtein += (m['protein'] as num).toInt();
    }
    final liveTip = await GeminiService.generateDailyTip(
      bmi: bmi,
      goal: widget.userData['goal'],
      diet: widget.userData['diet'],
      conditions: '',
      currW: (widget.userData['currW'] as num).toDouble(),
      targW: (widget.userData['targW'] as num).toDouble(),
      todayKcal: todayKcal,
      todayProtein: todayProtein,
    );
    if (!mounted) return;
    setState(() {
      _loadingTip = false;
      _aiTip = liveTip ?? {
        'title': 'Balanced Plate Reminder 🥗',
        'body': 'Fill half your plate with vegetables, a quarter with ${widget.userData['diet']} protein, and stay hydrated.'
      };
    });
  }

  Future<void> _pickImageSource() async {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: const Icon(Icons.camera_alt, color: Colors.teal),
            title: const Text('Take Photo with Camera'),
            onTap: () async {
              Navigator.pop(ctx);
              final picked = await _picker.pickImage(source: ImageSource.camera, imageQuality: 75);
              if (picked != null) setState(() => _selectedImage = File(picked.path));
            },
          ),
          ListTile(
            leading: const Icon(Icons.photo_library, color: Colors.teal),
            title: const Text('Choose Photo from Gallery'),
            onTap: () async {
              Navigator.pop(ctx);
              final picked = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 75);
              if (picked != null) setState(() => _selectedImage = File(picked.path));
            },
          ),
        ]),
      ),
    );
  }

  Future<void> _analyze() async {
    final text = _foodCtrl.text.trim();
    if (text.isEmpty && _selectedImage == null) return;
    setState(() {
      _analyzing = true;
      _status = null;
    });
    final result = await GeminiService.analyzeMeal(
      foodText: text,
      imageFile: _selectedImage,
      bmi: _calculateBmi(),
      goal: widget.userData['goal'],
      diet: widget.userData['diet'],
      conditions: '',
    );
    if (!mounted) return;
    setState(() {
      _analyzing = false;
      if (result['ok'] == true) {
        final res = result['data'] as Map<String, dynamic>;
        _identified = '${res['name'] ?? text}';
        _estKcal = (res['kcal'] as num?)?.toInt() ?? 350;
        _estProtein = (res['protein'] as num?)?.toInt() ?? 15;
        _estFat = (res['fat'] as num?)?.toInt() ?? 10;
        _estCarbs = (res['carbs'] as num?)?.toInt() ?? 45;
        _status = '${res['status'] ?? 'AI ANALYZED ✅'}';
        _tip = '${res['tip'] ?? ''}';
      } else {
        _identified = text.isEmpty ? 'Meal Photo' : text;
        _status = 'AI CONNECTION FAILED ⚠️';
        _tip = '${result['error']}';
      }
    });
  }

  Widget _macroTile(String label, String val, Color c) => Column(children: [
        Text(val, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: c)),
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.black54)),
      ]);

  Widget _mealPlanRow(String title, String desc) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 95, child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
          Expanded(child: Text(desc, style: const TextStyle(fontSize: 12))),
        ]),
      );
  @override
  Widget build(BuildContext context) {
    final bmi = _calculateBmi();
    final currW = (widget.userData['currW'] as num).toDouble();
    final targW = (widget.userData['targW'] as num).toDouble();

    final now = DateTime.now();
    final todayKey = _dateKey(now);
    final baseDates = [_dateKey(now.subtract(const Duration(days: 2))), _dateKey(now.subtract(const Duration(days: 1))), todayKey];
    for (final m in widget.mealLogs) {
      if (!baseDates.contains(m['dateKey'])) baseDates.insert(0, m['dateKey']);
    }

    final dayMeals = widget.mealLogs.where((m) => m['dateKey'] == _selectedDateKey).toList();
    int totalKcal = 0, totalProtein = 0;
    for (final m in dayMeals) {
      totalKcal += (m['kcal'] as num).toInt();
      totalProtein += (m['protein'] as num).toInt();


    }

    final selSteps = (widget.stepLogs[_selectedDateKey] as num?)?.toInt() ?? 0;
    final dayWorkouts = List<Map<String, dynamic>>.from((widget.userData['workoutLogs'] as List? ?? []).where((w) => w['dateKey'] == _selectedDateKey).map((e) => Map<String, dynamic>.from(e))); int workoutKcal = 0; for (final w in dayWorkouts) { workoutKcal += (w['kcal'] as num).toInt(); } final burnedKcal = (selSteps * currW * 0.0005).round() + workoutKcal;
    final netKcal = totalKcal - burnedKcal;
    final selWater = (widget.waterLogs[_selectedDateKey] as num?)?.toInt() ?? 0;
    final stepGoal = (widget.userData['stepGoal'] as num?)?.toInt() ?? 10000;
    final waterGoal = (widget.userData['waterGoal'] as num?)?.toInt() ?? (currW * 35).round().clamp(1500, 4500);

    final streak = _calculateStreak();


    return Scaffold(body: Column(children: [Container(padding: EdgeInsets.only(top: MediaQuery.of(context).padding.top + 12, left: 18, right: 14, bottom: 18), decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF0F766E), Color(0xFF14B8A6)], begin: Alignment.topLeft, end: Alignment.bottomRight), borderRadius: BorderRadius.vertical(bottom: Radius.circular(26))), child: Column(children: [Row(children: [Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(12)), child: const Icon(Icons.favorite, color: Colors.white, size: 22)), const SizedBox(width: 10), const Expanded(child: Text('Your Health Buddy', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: Colors.white))), InkWell(onTap: widget.onEdit, borderRadius: BorderRadius.circular(20), child: Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(20)), child: Row(children: [CircleAvatar(radius: 12, backgroundColor: Colors.white, child: Text('${widget.userData['name']}'.isNotEmpty ? '${widget.userData['name']}'[0].toUpperCase() : 'U', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F766E)))), const SizedBox(width: 6), Text('${widget.userData['name']} • BMI ${bmi.toStringAsFixed(1)}', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600))]))), IconButton(icon: const Icon(Icons.share, color: Colors.white, size: 20), onPressed: () => AppShareHelper.shareOnWhatsApp()), IconButton(icon: const Icon(Icons.logout, color: Colors.white, size: 20), onPressed: widget.onLogout)]), const SizedBox(height: 10), Row(children: [const Icon(Icons.calendar_today, color: Colors.white70, size: 15), const SizedBox(width: 6), Text('${_friendlyDate(_selectedDateKey)} • ${widget.userData['goal']}', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500)), const Spacer(), Text('$currW kg → $targW kg', style: const TextStyle(color: Colors.white70, fontSize: 12))])])), Expanded(child: SingleChildScrollView(







    padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [if (widget.activeSection == 0) ...[














          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.orange.shade100), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 3))]),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text('🔥 $streak-Day Active Streak', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.orange.shade900)),
                Text('Milestone Badges', style: TextStyle(fontSize: 11, color: Colors.orange.shade800)),
              ]),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 4, children: [
                Chip(label: const Text('🌱 First Step', style: TextStyle(fontSize: 11)), backgroundColor: streak >= 1 ? Colors.green.shade100 : Colors.grey.shade200),
                Chip(label: const Text('⚡ 3-Day Streak', style: TextStyle(fontSize: 11)), backgroundColor: streak >= 3 ? Colors.amber.shade200 : Colors.grey.shade200),
                Chip(label: const Text('🏆 7-Day Warrior', style: TextStyle(fontSize: 11)), backgroundColor: streak >= 7 ? Colors.amber.shade300 : Colors.grey.shade200),
                Chip(label: const Text('👟 10K Club', style: TextStyle(fontSize: 11)), backgroundColor: selSteps >= stepGoal ? Colors.teal.shade100 : Colors.grey.shade200),
                Chip(label: const Text('💧 Hydrated', style: TextStyle(fontSize: 11)), backgroundColor: selWater >= waterGoal ? Colors.blue.shade100 : Colors.grey.shade200),
              ]),
            ]),
          ),
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: baseDates.map((dKey) {
              final selected = dKey == _selectedDateKey;
              return Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text(_friendlyDate(dKey)), selected: selected, selectedColor: Colors.teal, labelStyle: TextStyle(color: selected ? Colors.white : Colors.black87, fontWeight: FontWeight.bold), onSelected: (_) => setState(() => _selectedDateKey = dKey)));
            }).toList()),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.teal.shade100), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 3))]),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('👟 Steps & Burn', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 4),
                Text('$selSteps steps', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.teal)),
                Text('Burned: ~$burnedKcal kcal', style: const TextStyle(fontSize: 12, color: Colors.deepOrange, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: (selSteps / stepGoal).clamp(0.0, 1.0), color: Colors.teal),
                if (_selectedDateKey == todayKey)
                  TextButton(onPressed: () => widget.onAddStepsManual(1000), child: const Text('+1,000 Walked', style: TextStyle(fontSize: 11))),
              ]),
            )),
            const SizedBox(width: 10),
            Expanded(child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.blue.shade50, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.blue.shade200)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('💧 Smart Hydration', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 4),
                Text('$selWater / $waterGoal ml', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.blue.shade800)),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: (selWater / waterGoal).clamp(0.0, 1.0), color: Colors.blue),
                if (_selectedDateKey == todayKey)
                  Row(children: [
                    TextButton(onPressed: () => widget.onAddWater(250), child: const Text('+250ml', style: TextStyle(fontSize: 11))),
                    TextButton(onPressed: () => widget.onAddWater(500), child: const Text('+500ml', style: TextStyle(fontSize: 11))),
                  ]),
              ]),
            )),
          ]),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.indigo.shade50, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.indigo.shade200)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${_friendlyDate(_selectedDateKey)} Nutrition & Net Balance', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.indigo.shade900)),
              const SizedBox(height: 10),
              Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                _macroTile('Eaten', '$totalKcal kcal', Colors.deepOrange),
                _macroTile('Burned', '$burnedKcal kcal', Colors.green.shade700),
                _macroTile('Net', '$netKcal kcal', Colors.indigo),
                _macroTile('Protein', '${totalProtein}g', Colors.teal),
              ]),
              if (dayMeals.isNotEmpty) ...[
                const Divider(height: 16),
                ...dayMeals.map((m) => Text('• ${m['name']}: ${m['kcal']} kcal (P:${m['protein']}g F:${m['fat']}g C:${m['carbs']}g)', style: const TextStyle(fontSize: 12))),
              ],
            ]),
          ),
          ], if (widget.activeSection == 1) ...[const SizedBox(height: 4),
          const Divider(height: 24),
          const Text('Snap Meal Photo or Scan Barcode', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          if (_selectedImage != null) ...[
            ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.file(_selectedImage!, height: 150, width: double.infinity, fit: BoxFit.cover)),
            const SizedBox(height: 8),
          ],
          TextField(controller: _foodCtrl, decoration: const InputDecoration(labelText: 'Food note (or snap photo / scan barcode)', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: OutlinedButton.icon(onPressed: _pickImageSource, icon: const Icon(Icons.camera_alt, size: 18), label: const Text('Photo'))),
            const SizedBox(width: 6),
            Expanded(child: OutlinedButton.icon(onPressed: _scanBarcode, icon: const Icon(Icons.qr_code_scanner, size: 18), label: const Text('Barcode'))),
            const SizedBox(width: 6),
            Expanded(child: ElevatedButton.icon(onPressed: _analyzing ? null : _analyze, icon: const Icon(Icons.auto_awesome, size: 18), label: Text(_analyzing ? '...' : 'AI Check'), style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white))),
          ]),
          if (_analyzing) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
          if (_status != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.green.shade50, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.teal)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('$_identified ($_estKcal kcal • P:${_estProtein}g F:${_estFat}g C:${_estCarbs}g)', style: const TextStyle(fontWeight: FontWeight.bold)),
                Text(_status!, style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal)),
                Text(_tip!, style: const TextStyle(fontSize: 12)),
                if (_estKcal > 0)
                  ElevatedButton.icon(
                    onPressed: () async {
                      await widget.onAddMeal({'dateKey': _selectedDateKey, 'name': _identified!, 'kcal': _estKcal, 'protein': _estProtein, 'fat': _estFat, 'carbs': _estCarbs});
                      setState(() { _status = null; _foodCtrl.clear(); _selectedImage = null; });
                      await _refreshAiTip();
                    },
                    icon: const Icon(Icons.add_task),
                    label: Text('Log Meal to ${_friendlyDate(_selectedDateKey)}'),
                  ),
              ]),
            ),
          ],
          ], if (widget.activeSection == 0) ...[const Divider(height: 24),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            const Text('📊 Weekly AI Health Report', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            TextButton.icon(onPressed: _loadingReport ? null : _fetchWeeklyReport, icon: const Icon(Icons.auto_graph, size: 18), label: Text(_loadingReport ? 'Analyzing...' : 'Generate')),
          ]),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.teal.shade100), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 3))]),
          ),], if (widget.activeSection == 0) ...[const Divider(height: 24), Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('Weekly AI Health Report', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)), TextButton.icon(onPressed: _loadingReport ? null : _fetchWeeklyReport, icon: const Icon(Icons.auto_graph, size: 18), label: Text(_loadingReport ? 'Analyzing...' : 'Generate'))]), Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.teal.shade100), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 3))]), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_weeklyReport ?? 'Tap Generate to get your 7-day nutrition, step & hydration summary from Gemini AI.', style: const TextStyle(fontSize: 13)),
              if (_weeklyReport != null)
                TextButton.icon(onPressed: () => AppShareHelper.shareOnWhatsApp('📊 *My Weekly Smart Health AI Report*\n\n$_weeklyReport'), icon: const Icon(Icons.share, color: Colors.green), label: const Text('Share Report on WhatsApp')),
            ]),
          ),
          ], if (widget.activeSection == 1) ...[const Divider(height: 24),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            const Expanded(child: Text('🥗 AI Daily Food Plan', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
            TextButton.icon(onPressed: _loadingMealPlan ? null : _fetchDailyMealPlan, icon: const Icon(Icons.refresh, size: 18), label: Text(_loadingMealPlan ? '...' : 'Refresh')),
          ]),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.teal.shade100), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 3))]),
            child: _loadingMealPlan
                ? const Center(child: CircularProgressIndicator())
                : _dailyMealPlan != null
                    ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Daily Target: ~${_dailyMealPlan!['targetKcal']} kcal', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.amber.shade900)),
                        const Divider(height: 12),
                        _mealPlanRow('🌅 Breakfast', '${_dailyMealPlan!['breakfast']}'),
                        _mealPlanRow('☀️ Lunch', '${_dailyMealPlan!['lunch']}'),
                        _mealPlanRow('🍎 Snack', '${_dailyMealPlan!['snack']}'),
                        _mealPlanRow('🌙 Dinner', '${_dailyMealPlan!['dinner']}'),
                        Text('💡 ${_dailyMealPlan!['note']}', style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic)),
                      ])
                    : Text(_mealPlanError ?? 'Tap Refresh for your personalized daily meal plan.'),
          ),
          ], if (widget.activeSection == 0) ...[const Divider(height: 24),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.teal.shade50, borderRadius: BorderRadius.circular(12)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Expanded(child: Text(_aiTip['title']!, style: const TextStyle(fontWeight: FontWeight.bold))),
                IconButton(icon: const Icon(Icons.refresh, size: 18), onPressed: _loadingTip ? null : _refreshAiTip),
              ]),
              Text(_aiTip['body']!, style: const TextStyle(fontSize: 13)),
            ]),
          ),
          const Divider(height: 24),
          Text('Weight Tracker: Current $currW kg → Target $targW kg', style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: _wCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Log Today Weight (kg)', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            ElevatedButton(
              onPressed: () async {
                final w = double.tryParse(_wCtrl.text.trim());
                if (w != null && w >= 20 && w <= 300) {
                  await widget.onLogW(w);
                  _wCtrl.clear();
                }
              },
              child: const Text('Save'),
            ),
          ]),
          ], if (widget.activeSection == 2) ...[Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.teal.shade100), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 3))]), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Workout & Exercise Logger', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F766E))), const SizedBox(height: 8), Row(children: [Expanded(flex: 2, child: DropdownButtonFormField<String>(initialValue: _selectedEx, isExpanded: true, items: _exOptions.map((e) => DropdownMenuItem(value: e, child: Text(e, overflow: TextOverflow.ellipsis))).toList(), onChanged: (v) => setState(() => _selectedEx = v!), decoration: const InputDecoration(labelText: 'Activity', border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)))), const SizedBox(width: 8), Expanded(child: TextField(controller: _durCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Mins', border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8))))]), if (_selectedEx == 'Other') ...[const SizedBox(height: 8), TextField(controller: _customExCtrl, decoration: const InputDecoration(labelText: 'Specify Exercise', border: OutlineInputBorder()))], const SizedBox(height: 8), SizedBox(width: double.infinity, child: ElevatedButton.icon(onPressed: _loggingEx ? null : () async { final mins = int.tryParse(_durCtrl.text.trim()) ?? 30; final act = _selectedEx == 'Other' ? (_customExCtrl.text.trim().isEmpty ? 'Workout' : _customExCtrl.text.trim()) : _selectedEx; setState(() => _loggingEx = true); final res = await GeminiService.analyzeMeal(foodText: 'Exercise burned calories: $act for $mins min, weight $currW kg, condition ${widget.userData['conditions'] ?? 'None'}', bmi: bmi, goal: widget.userData['goal'], diet: widget.userData['diet']); final burned = res['ok'] == true ? ((res['data']['kcal'] as num?)?.toInt() ?? (mins * 5)) : (mins * 5); final tipMsg = res['ok'] == true ? '${res['data']['tip'] ?? ''}' : 'Great job!'; final allW = List<Map<String, dynamic>>.from(widget.userData['workoutLogs'] as List? ?? []); allW.add({'dateKey': _selectedDateKey, 'name': '$act ($mins min)', 'kcal': burned}); widget.userData['workoutLogs'] = allW; await UserStorage.saveUser(widget.userData['mobile'], widget.userData); if (mounted) setState(() { _loggingEx = false; _exTip = 'Logged $act ($mins min): -$burned kcal. $tipMsg'; }); }, icon: const Icon(Icons.fitness_center, size: 18), label: Text(_loggingEx ? 'Calculating...' : 'Log Exercise & Burned Calories'), style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white))), if (_exTip != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_exTip!, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF0F766E)))), if (dayWorkouts.isNotEmpty) ...[const Divider(height: 14), ...dayWorkouts.map((w) => Text('  ${w['name']}: -${w['kcal']} kcal', style: const TextStyle(fontSize: 12)))]]))],]),),),]),);


  }
}
class HealthChatTab extends StatefulWidget {
  final Map<String, dynamic> userData;
  final VoidCallback onLogout;
  const HealthChatTab({super.key, required this.userData, required this.onLogout});
  @override
  State<HealthChatTab> createState() => _HealthChatTabState();
}

class _HealthChatTabState extends State<HealthChatTab> {
  final _msgCtrl = TextEditingController();
  final List<Map<String, String>> _messages = [
    {'role': 'model', 'text': 'Hello! Ask me anything about your diet, steps, calories, or health habits.'}
  ];
  bool _sending = false;

  double _bmi() {
    final h = (widget.userData['heightCm'] as num).toDouble() / 100.0;
    final w = (widget.userData['currW'] as num).toDouble();
    return h <= 0 ? 0.0 : w / (h * h);
  }

  Future<void> _send() async {
    final txt = _msgCtrl.text.trim();
    if (txt.isEmpty || _sending) return;
    setState(() {
      _messages.add({'role': 'user', 'text': txt});
      _msgCtrl.clear();
      _sending = true;
    });
    final reply = await GeminiService.chatHealth(
      history: _messages,
      userMessage: txt,
      userData: widget.userData,
      bmi: _bmi(),
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      _messages.add({'role': 'model', 'text': reply});
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('AI Health Assistant'), actions: [IconButton(icon: const Icon(Icons.logout), onPressed: widget.onLogout)]),
      body: Column(children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(14),
            itemCount: _messages.length,
            itemBuilder: (_, i) {
              final isUser = _messages[i]['role'] == 'user';
              return Align(
                alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: isUser ? Colors.teal : Colors.grey.shade200, borderRadius: BorderRadius.circular(12)),
                  child: Text(_messages[i]['text'] ?? '', style: TextStyle(color: isUser ? Colors.white : Colors.black87)),
                ),
              );
            },
          ),
        ),
        if (_sending) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(children: [
            Expanded(child: TextField(controller: _msgCtrl, decoration: const InputDecoration(hintText: 'Ask health question...', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            IconButton.filled(onPressed: _send, icon: const Icon(Icons.send)),
          ]),
        ),
      ]),
    );
  }
}

class ProfileTab extends StatefulWidget {
  final Map<String, dynamic> userData;
  final List<Map<String, dynamic>> weightLogs, mealLogs;
  final Map<String, dynamic> stepLogs, waterLogs;
  final Future<void> Function(Map<String, dynamic>) onSave;
  final VoidCallback onLogout;
  const ProfileTab({
    super.key,
    required this.userData,
    required this.weightLogs,
    required this.mealLogs,
    required this.stepLogs,
    required this.waterLogs,
    required this.onSave,
    required this.onLogout,
  });
  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  late final _nameCtrl = TextEditingController(text: '${widget.userData['name']}');
  late final _ageCtrl = TextEditingController(text: '${widget.userData['age']}');
  late final _hCtrl = TextEditingController(text: '${widget.userData['heightCm']}');
  late final _targCtrl = TextEditingController(text: '${widget.userData['targW']}');
  late final _calGoalCtrl = TextEditingController(text: '${widget.userData['calorieGoal'] ?? 2000}');
  late final _stepGoalCtrl = TextEditingController(text: '${widget.userData['stepGoal'] ?? 10000}');
  late final _waterGoalCtrl = TextEditingController(text: '${widget.userData['waterGoal'] ?? 2500}');
  late String _goal = '${widget.userData['goal']}';
  static const List<String> _condOptions = ['None', 'Diabetes', 'PCOS / PCOD', 'Hypertension (High BP)', 'Thyroid', 'High Cholesterol', 'Acidity / Gastritis', 'Other']; late String _selectedCond = _condOptions.contains('${widget.userData['conditions'] ?? 'None'}') ? '${widget.userData['conditions'] ?? 'None'}' : 'Other'; late final _condCtrl = TextEditingController(text: _condOptions.contains('${widget.userData['conditions'] ?? 'None'}') ? '' : '${widget.userData['conditions'] ?? ''}');
  late bool _mealNotifs = widget.userData['mealNotifications'] ?? true; late TimeOfDay _bTime = TimeOfDay(hour: (widget.userData['bHour'] as num?)?.toInt() ?? 8, minute: (widget.userData['bMin'] as num?)?.toInt() ?? 30); late TimeOfDay _lTime = TimeOfDay(hour: (widget.userData['lHour'] as num?)?.toInt() ?? 13, minute: (widget.userData['lMin'] as num?)?.toInt() ?? 0); late TimeOfDay _sTime = TimeOfDay(hour: (widget.userData['sHour'] as num?)?.toInt() ?? 17, minute: (widget.userData['sMin'] as num?)?.toInt() ?? 0); late TimeOfDay _dTime = TimeOfDay(hour: (widget.userData['dHour'] as num?)?.toInt() ?? 20, minute: (widget.userData['dMin'] as num?)?.toInt() ?? 30); Future<void> _pickMealTime(String label, TimeOfDay cur, ValueChanged<TimeOfDay> onPicked) async { final picked = await showTimePicker(context: context, initialTime: cur, helpText: 'Select $label Reminder Time'); if (picked != null) setState(() => onPicked(picked)); } Widget _timeChip(String label, TimeOfDay t, ValueChanged<TimeOfDay> onPicked) => ActionChip(avatar: const Icon(Icons.access_time, size: 16, color: Colors.teal), label: Text('$label: ${t.format(context)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)), onPressed: () => _pickMealTime(label, t, onPicked));
  late String _diet = '${widget.userData['diet']}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Profile, Limits & Reports'), actions: [IconButton(icon: const Icon(Icons.logout), onPressed: widget.onLogout)]),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ElevatedButton.icon(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => History60Page(
                  userData: widget.userData,
                  weightLogs: widget.weightLogs,
                  mealLogs: widget.mealLogs,
                  stepLogs: widget.stepLogs,
                  waterLogs: widget.waterLogs,
                ),
              ),
            ),
            icon: const Icon(Icons.calendar_month),
            label: const Text('View 60-Day Date-Wise History & Report'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.indigo.shade700,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
          const Divider(height: 24),
          TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: TextField(controller: _ageCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Age', border: OutlineInputBorder()))),
            const SizedBox(width: 10),
            Expanded(child: TextField(controller: _hCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Height (cm)', border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 12),
          TextField(controller: _targCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Target Weight (kg)', border: OutlineInputBorder())),
          const SizedBox(height: 16),
          const Text('Daily Targets & Limits', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: _calGoalCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Calorie Limit (kcal)', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: _stepGoalCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Step Goal', border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 12),
          TextField(controller: _waterGoalCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Daily Water Target (ml)', border: OutlineInputBorder())),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            initialValue: ['Weight Loss', 'Muscle Gain', 'Maintain Weight'].contains(_goal) ? _goal : 'Weight Loss',
            items: ['Weight Loss', 'Muscle Gain', 'Maintain Weight'].map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
            onChanged: (v) => setState(() => _goal = v!),
            decoration: const InputDecoration(labelText: 'Fitness Goal', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: ['Balanced', 'Vegetarian', 'High Protein', 'Low Carb'].contains(_diet) ? _diet : 'Balanced',
            items: ['Balanced', 'Vegetarian', 'High Protein', 'Low Carb'].map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
            onChanged: (v) => setState(() => _diet = v!),
            decoration: const InputDecoration(labelText: 'Diet Preference', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(initialValue: _selectedCond, items: _condOptions.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(), onChanged: (v) => setState(() => _selectedCond = v!), decoration: const InputDecoration(labelText: 'Health Condition', border: OutlineInputBorder())), if (_selectedCond == 'Other') ...[const SizedBox(height: 12), TextField(controller: _condCtrl, decoration: const InputDecoration(labelText: 'Specify Health Condition', border: OutlineInputBorder()))],
          const SizedBox(height: 8),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('AI Meal Reminder Notifications', style: TextStyle(fontWeight: FontWeight.bold)), subtitle: const Text('Tap any meal time below to customize'), value: _mealNotifs, onChanged: (v) async { setState(() => _mealNotifs = v); if (!v) await NotificationService.cancelAll(); }), if (_mealNotifs) Wrap(spacing: 8, runSpacing: 6, children: [_timeChip('Breakfast', _bTime, (t) => _bTime = t), _timeChip('Lunch', _lTime, (t) => _lTime = t), _timeChip('Snack', _sTime, (t) => _sTime = t), _timeChip('Dinner', _dTime, (t) => _dTime = t)]),
          const SizedBox(height: 18),
          ElevatedButton.icon(
            onPressed: () async {
              final updated = Map<String, dynamic>.from(widget.userData);
              updated['name'] = _nameCtrl.text.trim();
              updated['age'] = _ageCtrl.text.trim();
              updated['heightCm'] = double.tryParse(_hCtrl.text.trim()) ?? updated['heightCm'];
              updated['targW'] = double.tryParse(_targCtrl.text.trim()) ?? updated['targW'];
              updated['calorieGoal'] = int.tryParse(_calGoalCtrl.text.trim()) ?? 2000;
              updated['stepGoal'] = int.tryParse(_stepGoalCtrl.text.trim()) ?? 10000;
              updated['waterGoal'] = int.tryParse(_waterGoalCtrl.text.trim()) ?? 2500;
              updated['goal'] = _goal;
              updated['diet'] = _diet;
              final finalCond = _selectedCond == 'Other' ? (_condCtrl.text.trim().isEmpty ? 'None' : _condCtrl.text.trim()) : _selectedCond; updated['conditions'] = finalCond; updated['mealNotifications'] = _mealNotifs; updated['bHour'] = _bTime.hour; updated['bMin'] = _bTime.minute; updated['lHour'] = _lTime.hour; updated['lMin'] = _lTime.minute; updated['sHour'] = _sTime.hour; updated['sMin'] = _sTime.minute; updated['dHour'] = _dTime.hour; updated['dMin'] = _dTime.minute; if (_mealNotifs && !kIsWeb) { final hM = ((updated['heightCm'] as num).toDouble()) / 100; final plan = await GeminiService.generateMealPlan(heightCm: (updated['heightCm'] as num).toDouble(), currW: (updated['currW'] as num).toDouble(), targW: (updated['targW'] as num).toDouble(), bmi: (updated['currW'] as num).toDouble() / (hM * hM), age: '${updated['age']}', goal: _goal, diet: _diet, conditions: finalCond); if (plan['ok'] == true) { final d = plan['data'] as Map<String, dynamic>; await NotificationService.scheduleAiMealReminders(enabled: true, breakfast: '${d['breakfast']}', lunch: '${d['lunch']}', snack: '${d['snack']}', dinner: '${d['dinner']}', bHour: _bTime.hour, bMin: _bTime.minute, lHour: _lTime.hour, lMin: _lTime.minute, sHour: _sTime.hour, sMin: _sTime.minute, dHour: _dTime.hour, dMin: _dTime.minute); } } else if (!_mealNotifs) { await NotificationService.cancelAll(); } await widget.onSave(updated);
            },
            icon: const Icon(Icons.save),
            label: const Text('Save Profile & Daily Limits'),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => AppShareHelper.shareOnWhatsApp(),
            icon: const Icon(Icons.share, color: Colors.green),
            label: const Text('Share App on WhatsApp'),
          ),
        ]),
      ),
    );
  }
}


class History60Page extends StatefulWidget {
  final Map<String, dynamic> userData;
  final List<Map<String, dynamic>> weightLogs, mealLogs;
  final Map<String, dynamic> stepLogs, waterLogs;
  const History60Page({
    super.key,
    required this.userData,
    required this.weightLogs,
    required this.mealLogs,
    required this.stepLogs,
    required this.waterLogs,
  });
  @override
  State<History60Page> createState() => _History60PageState();
}

class _History60PageState extends State<History60Page> {
  bool _activeOnly = false;

  String _dateKey(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  String _formatLabel(DateTime dt, int daysAgo) {
    if (daysAgo == 0) return 'Today (${dt.day}/${dt.month})';
    if (daysAgo == 1) return 'Yesterday (${dt.day}/${dt.month})';
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${weekdays[dt.weekday - 1]}, ${dt.day} ${months[dt.month - 1]} ${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final currW = (widget.userData['currW'] as num).toDouble();
    final startW = (widget.userData['startW'] as num).toDouble();
    final stepGoal = (widget.userData['stepGoal'] as num?)?.toInt() ?? 10000;
    final waterGoal = (widget.userData['waterGoal'] as num?)?.toInt() ?? 2500;

    final weightByDate = <String, double>{};
    for (final w in widget.weightLogs) {
      weightByDate['${w['dateKey']}'] = (w['w'] as num).toDouble();
    }

    int sumSteps = 0, sumBurned = 0, sumWater = 0;
    final days = <Map<String, dynamic>>[];

    for (int i = 0; i < 60; i++) {
      final dt = now.subtract(Duration(days: i));
      final k = _dateKey(dt);
      final steps = (widget.stepLogs[k] as num?)?.toInt() ?? 0;
      final water = (widget.waterLogs[k] as num?)?.toInt() ?? 0;
      final wVal = weightByDate[k];
      final dayMeals = widget.mealLogs.where((m) => m['dateKey'] == k).toList();
      int eaten = 0;
      for (final m in dayMeals) {
        eaten += (m['kcal'] as num).toInt();
      }
      final burned = (steps * (wVal ?? currW) * 0.0005).round();

      sumSteps += steps;
      sumBurned += burned;
      sumWater += water;

      final hasData = steps > 0 || water > 0 || eaten > 0 || wVal != null;
      if (!_activeOnly || hasData) {
        days.add({
          'label': _formatLabel(dt, i),
          'steps': steps,
          'burned': burned,
          'eaten': eaten,
          'water': water,
          'weight': wVal,
          'hasData': hasData,
        });
      }
    }

    final diffW = currW - startW;
    final diffStr = diffW == 0
        ? '0.0 kg'
        : diffW > 0
            ? '+${diffW.toStringAsFixed(1)} kg'
            : '${diffW.toStringAsFixed(1)} kg';
    return Scaffold(
      appBar: AppBar(title: const Text('60-Day Date-Wise History')),
      body: Column(
        children: [
          Container(
            margin: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.teal.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.teal.shade200),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    Column(children: [
                      Text('$sumSteps', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.teal)),
                      const Text('60d Steps', style: TextStyle(fontSize: 11, color: Colors.black54)),
                    ]),
                    Column(children: [
                      Text('$sumBurned kcal', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.deepOrange)),
                      const Text('60d Burned', style: TextStyle(fontSize: 11, color: Colors.black54)),
                    ]),
                    Column(children: [
                      Text('${(sumWater / 1000).toStringAsFixed(1)} L', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.blue.shade800)),
                      const Text('60d Water', style: TextStyle(fontSize: 11, color: Colors.black54)),
                    ]),
                    Column(children: [
                      Text('$currW kg ($diffStr)', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.indigo)),
                      const Text('Weight Trend', style: TextStyle(fontSize: 11, color: Colors.black54)),
                    ]),
                  ],
                ),
                const Divider(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Showing ${days.length} days', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    FilterChip(
                      label: const Text('Active Days Only', style: TextStyle(fontSize: 12)),
                      selected: _activeOnly,
                      selectedColor: Colors.teal.shade200,
                      onSelected: (v) => setState(() => _activeOnly = v),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: days.isEmpty
                ? const Center(child: Text('No logged activity found in the last 60 days.'))
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
                    itemCount: days.length,
                    itemBuilder: (_, idx) {
                      final d = days[idx];
                      final wVal = d['weight'] as double?;
                      return Card(
                        elevation: 0.5,
                        margin: const EdgeInsets.only(bottom: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: d['hasData'] ? Colors.teal.shade200 : Colors.grey.shade300),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('${d['label']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: wVal != null ? Colors.indigo.shade50 : Colors.grey.shade100,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      wVal != null ? '⚖️ ${wVal.toStringAsFixed(1)} kg' : '⚖️ No weight log',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: wVal != null ? Colors.indigo.shade900 : Colors.black45,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('👟 ${d['steps']}/$stepGoal', style: const TextStyle(fontSize: 12, color: Colors.teal, fontWeight: FontWeight.w600)),
                                  Text('🔥 ${d['burned']} kcal', style: const TextStyle(fontSize: 12, color: Colors.deepOrange, fontWeight: FontWeight.w600)),
                                  Text('💧 ${d['water']}/$waterGoal ml', style: TextStyle(fontSize: 12, color: Colors.blue.shade800, fontWeight: FontWeight.w600)),
                                  Text('🍽️ ${d['eaten']} kcal', style: const TextStyle(fontSize: 12, color: Colors.black87, fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}










