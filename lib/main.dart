import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_v2ray_client/flutter_v2ray.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const IGhostApp());
}

class IGhostApp extends StatelessWidget {
  const IGhostApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'iGhost',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF09090B),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFE50914),
          secondary: Color(0xFFFF2A36),
          surface: Color(0xFF131318),
        ),
      ),
      home: const HomeScreen(),
    );
  }
}

class ServerNode {
  final String name;
  final String flag;
  final String protocol;
  final String link;
  int? pingMs;

  ServerNode({
    required this.name,
    required this.flag,
    required this.protocol,
    required this.link,
    this.pingMs,
  });

  factory ServerNode.fromJson(Map<String, dynamic> json) {
    return ServerNode(
      name: json['name'] ?? 'Unknown Server',
      flag: json['flag'] ?? '🌐',
      protocol: json['protocol'] ?? 'STEALTH',
      link: json['link'] ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'flag': flag,
        'protocol': protocol,
        'link': link,
      };
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  static const String _remoteServersUrl =
      'https://raw.githubusercontent.com/Beastdzd/ighost-vpn/main/servers.json';

  final ValueNotifier<V2RayStatus> _v2rayStatus =
      ValueNotifier<V2RayStatus>(V2RayStatus());

  late final V2ray _v2ray = V2ray(
    onStatusChanged: (status) {
      _v2rayStatus.value = status;
    },
  );

  late final AnimationController _pulseController;
  List<ServerNode> _servers = [];
  int _selectedIndex = 0;
  bool _isLoadingServers = false;
  bool _isConnecting = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    _initV2rayAndServers();
  }

  Future<void> _initV2rayAndServers() async {
    await _v2ray.initialize(
      notificationIconResourceType: "mipmap",
      notificationIconResourceName: "ic_launcher",
    );
    await _loadSavedServers();
    await _fetchRemoteServers();
  }

  Future<void> _loadSavedServers() async {
    final prefs = await SharedPreferences.getInstance();
    final savedJson = prefs.getString('cached_servers');
    if (savedJson != null) {
      final List<dynamic> decoded = jsonDecode(savedJson);
      setState(() {
        _servers = decoded.map((e) => ServerNode.fromJson(e)).toList();
      });
    } else {
      setState(() {
        _servers = [
          ServerNode(
            name: 'Demo Node (Paste Link to Test)',
            flag: '👻',
            protocol: 'VLESS + REALITY',
            link: '',
          ),
        ];
      });
    }
  }

  Future<void> _saveServersToCache() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(_servers.map((e) => e.toJson()).toList());
    await prefs.setString('cached_servers', encoded);
  }

  Future<void> _fetchRemoteServers() async {
    setState(() => _isLoadingServers = true);
    try {
      final response = await http
          .get(Uri.parse(_remoteServersUrl))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        final fetched = data.map((e) => ServerNode.fromJson(e)).toList();
        if (fetched.isNotEmpty) {
          setState(() {
            final customServers =
                _servers.where((s) => s.flag == '⚡').toList();
            _servers = [...customServers, ...fetched];
            if (_selectedIndex >= _servers.length) _selectedIndex = 0;
          });
          await _saveServersToCache();
        }
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isLoadingServers = false);
    }
  }

  Future<void> _importFromClipboard() async {
    final clipData = await Clipboard.getData('text/plain');
    final rawLink = clipData?.text?.trim() ?? '';

    if (rawLink.isEmpty) {
      _showSnack('Clipboard is empty. Copy a vless:// or vmess:// link first.');
      return;
    }

    try {
      final parser = V2ray.parseFromURL(rawLink);
      final remark =
          parser.remark.isNotEmpty ? parser.remark : 'Custom Stealth Node';
      final newNode = ServerNode(
        name: remark,
        flag: '⚡',
        protocol: rawLink.split('://').first.toUpperCase(),
        link: rawLink,
      );

      setState(() {
        _servers.insert(0, newNode);
        _selectedIndex = 0;
      });
      await _saveServersToCache();
      _showSnack('Imported: $remark');
      await _pingSelectedServer();
    } catch (e) {
      _showSnack('Invalid VPN link format.');
    }
  }

  Future<void> _pingSelectedServer() async {
    if (_servers.isEmpty) return;
    final server = _servers[_selectedIndex];
    if (server.link.isEmpty || server.link.contains('127.0.0.1')) return;

    try {
      final parser = V2ray.parseFromURL(server.link);
      final delay = await _v2ray.getServerDelay(
        config: parser.getFullConfiguration(),
      );
      if (mounted) {
        setState(() {
          server.pingMs = delay;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          server.pingMs = -1;
        });
      }
    }
  }

  Future<void> _toggleConnection(bool isConnected) async {
    if (isConnected) {
      await _v2ray.stopV2Ray();
      return;
    }

    if (_servers.isEmpty) return;
    final currentServer = _servers[_selectedIndex];

    if (currentServer.link.isEmpty ||
        currentServer.link.contains('127.0.0.1')) {
      _showSnack(
        'No active server link yet. Tap "Paste Config" to add a test link!',
      );
      return;
    }

    setState(() => _isConnecting = true);
    try {
      final parser = V2ray.parseFromURL(currentServer.link);
      final granted = await _v2ray.requestPermission();
      if (!granted) {
        _showSnack('VPN permission denied by system.');
        return;
      }

      await _v2ray.startV2Ray(
        remark: 'iGhost - ${currentServer.name}',
        config: parser.getFullConfiguration(),
        proxyOnly: false,
        notificationDisconnectButtonName: 'DISCONNECT',
      );
    } catch (e) {
      _showSnack('Connection failed: $e');
    } finally {
      if (mounted) setState(() => _isConnecting = false);
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: Colors.white)),
        backgroundColor: const Color(0xFF1E1E24),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String _formatBytes(num bytes) {
    if (bytes < 1024) return '${bytes.toInt()} B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  void _openServerSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF131318),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey[700],
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'SELECT STEALTH NODE',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2,
                      color: Colors.white,
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _fetchRemoteServers();
                    },
                    icon: const Icon(Icons.refresh, color: Color(0xFFE50914)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _servers.length,
                  itemBuilder: (context, index) {
                    final s = _servers[index];
                    final isSelected = index == _selectedIndex;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF09090B),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isSelected
                              ? const Color(0xFFE50914)
                              : const Color(0xFF261618),
                          width: 1.5,
                        ),
                      ),
                      child: ListTile(
                        leading: Text(
                          s.flag,
                          style: const TextStyle(fontSize: 26),
                        ),
                        title: Text(
                          s.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                        subtitle: Text(
                          s.protocol,
                          style: const TextStyle(
                            color: Color(0xFFE50914),
                            fontSize: 12,
                          ),
                        ),
                        trailing: isSelected
                            ? const Icon(
                                Icons.check_circle,
                                color: Color(0xFFE50914),
                              )
                            : null,
                        onTap: () {
                          setState(() => _selectedIndex = index);
                          Navigator.pop(ctx);
                          _pingSelectedServer();
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeServer =
        _servers.isNotEmpty ? _servers[_selectedIndex] : null;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFFE50914).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.shield_moon_rounded,
                color: Color(0xFFE50914),
                size: 22,
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'iGHOST',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                letterSpacing: 2.5,
                fontSize: 20,
                color: Colors.white,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Paste Config Link',
            onPressed: _importFromClipboard,
            icon: const Icon(Icons.content_paste_go_rounded,
                color: Color(0xFFE50914)),
          ),
        ],
      ),
      body: ValueListenableBuilder<V2RayStatus>(
        valueListenable: _v2rayStatus,
        builder: (context, status, _) {
          final isConnected = status.state.toUpperCase() == 'CONNECTED';

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF131318),
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(
                        color: isConnected
                            ? const Color(0xFFE50914)
                            : const Color(0xFF261618),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.circle,
                          size: 10,
                          color: isConnected
                              ? const Color(0xFF00E676)
                              : const Color(0xFFE50914),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          isConnected
                              ? 'STEALTH TUNNEL ACTIVE • ${status.duration}'
                              : (_isConnecting
                                  ? 'ESTABLISHING TUNNEL...'
                                  : 'UNPROTECTED • READY'),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.1,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: () => _toggleConnection(isConnected),
                    child: AnimatedBuilder(
                      animation: _pulseController,
                      builder: (context, child) {
                        final glowSpread = isConnected
                            ? 14.0 + (_pulseController.value * 12.0)
                            : 4.0;
                        return Container(
                          width: 190,
                          height: 190,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF131318),
                            border: Border.all(
                              color: isConnected
                                  ? const Color(0xFFFF2A36)
                                  : const Color(0xFFE50914),
                              width: 3,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFFE50914).withValues(
                                    alpha: isConnected ? 0.55 : 0.25),
                                blurRadius: 30,
                                spreadRadius: glowSpread,
                              ),
                            ],
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.power_settings_new_rounded,
                                size: 64,
                                color: isConnected
                                    ? Colors.white
                                    : const Color(0xFFE50914),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                isConnected ? 'DISCONNECT' : 'CONNECT',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.8,
                                  fontSize: 13,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0xFF131318),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFF261618)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _StatColumn(
                          icon: Icons.arrow_downward_rounded,
                          label: 'DOWNLOAD',
                          speed: '${_formatBytes(status.downloadSpeed)}/s',
                          total: _formatBytes(status.download),
                        ),
                        Container(
                          width: 1,
                          height: 42,
                          color: const Color(0xFF261618),
                        ),
                        _StatColumn(
                          icon: Icons.arrow_upward_rounded,
                          label: 'UPLOAD',
                          speed: '${_formatBytes(status.uploadSpeed)}/s',
                          total: _formatBytes(status.upload),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  InkWell(
                    onTap: _openServerSheet,
                    borderRadius: BorderRadius.circular(18),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF131318),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: const Color(0xFFE50914)),
                      ),
                      child: Row(
                        children: [
                          Tex
