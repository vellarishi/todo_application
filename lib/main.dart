
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'screens/home_screen.dart';
import 'service/notification_service.dart';
import 'service/secure_storage_service.dart';
import 'providers/task_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: 'https://bfofwhsodixbsosraatr.supabase.co',
    publishableKey: 'sb_publishable_Gc9iorcclfWWKkOhflgWgw_TPI_1E8V',
    authOptions: FlutterAuthClientOptions(
      localStorage: SecureStorageService(),
    ),
  );

  await NotificationService.initialize();
  await NotificationService.requestPermission();
  await NotificationService.showTestNotification();

  runApp(const MyApp());
}

final supabase = Supabase.instance.client;

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      child: ChangeNotifierProvider(
        create: (context) => TaskProvider(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Todo Application',
          home: StreamBuilder<AuthState>(
            stream: supabase.auth.onAuthStateChange,
            builder: (context, snapshot) {
              final session =
                  snapshot.data?.session ?? supabase.auth.currentSession;

              if (session != null) {
                return const HomeScreen();
              }

              return const LoginScreen();
            },
          ),
        ),
      ),
    );
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();

  bool isLogin = true;
  bool isLoading = false;
  bool isGoogleLoading = false;

  Future<void> authenticate() async {
    if (emailController.text.trim().isEmpty ||
        passwordController.text.isEmpty) {
      showMessage('Please enter email and password');
      return;
    }

    setState(() => isLoading = true);

    try {
      if (isLogin) {
        await supabase.auth.signInWithPassword(
          email: emailController.text.trim(),
          password: passwordController.text,
        );

        showMessage('Login successful!');
      } else {
        final response = await supabase.auth.signUp(
          email: emailController.text.trim(),
          password: passwordController.text,
        );

        if (response.session == null) {
          showMessage('Please check your email for confirmation.');
        } else {
          showMessage('Account created successfully!');
        }
      }
    } on AuthException catch (error) {
      showMessage(error.message);
    } catch (error) {
      debugPrint('AUTHENTICATION ERROR: $error');
      showMessage('Something went wrong. Please try again.');
    } finally {
      if (mounted) {
        setState(() => isLoading = false);
      }
    }
  }

  Future<void> googleLogin() async {
    if (isGoogleLoading) return;

    setState(() => isGoogleLoading = true);

    try {
      debugPrint('GOOGLE LOGIN STARTED');

      final result = await supabase.auth.signInWithOAuth(
        OAuthProvider.google,
          redirectTo: 'com.example.todoapp://login-callback',
      );

      debugPrint('GOOGLE OAUTH RESULT: $result');
    } on AuthException catch (error) {
      debugPrint('GOOGLE AUTH ERROR: ${error.message}');
      showMessage(error.message);
    } catch (error, stackTrace) {
      debugPrint('GOOGLE LOGIN ERROR: $error');
      debugPrint('$stackTrace');
      showMessage('Google login failed: $error');
    } finally {
      if (mounted) {
        setState(() => isGoogleLoading = false);
      }
    }
  }

  void showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Todo Application'),
        centerTitle: true,
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              isLogin ? 'Welcome Back!' : 'Create Account',
              style: const TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 25),

            TextField(
              controller: emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Email',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.email),
              ),
            ),

            const SizedBox(height: 16),

            TextField(
              controller: passwordController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Password',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.lock),
              ),
            ),

            const SizedBox(height: 20),

            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: isLoading ? null : authenticate,
                child: isLoading
                    ? const CircularProgressIndicator()
                    : Text(isLogin ? 'Login' : 'Sign Up'),
              ),
            ),

            TextButton(
              onPressed: () {
                setState(() {
                  isLogin = !isLogin;
                });
              },
              child: Text(
                isLogin
                    ? 'Create a new account'
                    : 'Already have an account? Login',
              ),
            ),

            const Divider(height: 30),

            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: isGoogleLoading ? null : googleLogin,
                icon: const Icon(Icons.g_mobiledata),
                label: isGoogleLoading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                        ),
                      )
                    : const Text('Continue with Google'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
