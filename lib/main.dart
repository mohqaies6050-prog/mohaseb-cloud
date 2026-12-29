import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

const _blue = Color(0xFF0D63A5);
const _databaseKey = 'mohaseb_v6_database';
const _version = '18.0 Ultimate';
const _legacyInvoicesKey = 'mohaseb_invoices_v1';
const _currencies = <String, String>{
  'YER_OLD': 'ريال يمني قديم',
  'YER_NEW': 'ريال يمني جديد',
  'SAR': 'ريال سعودي',
  'USD': 'دولار أمريكي',
};
const _cashboxes = <String>[
  'الصندوق الرئيسي',
  'صندوق الدباب',
  'صندوق محمد قيس',
  'جوالِي',
  'ون كاش',
  'جيب',
  'البدوي للصرافة',
];
const _warehouses = <String>[
  'المخزن الرئيسي',
  'مخزن الدباب',
  'مخزن محمد قيس',
];
const _users = <BusinessUser>[
  BusinessUser(
    id: 'A',
    name: 'المدير العام',
    role: UserRole.admin,
    warehouse: 'المخزن الرئيسي',
    cashbox: 'الصندوق الرئيسي',
    salesPrefix: 'A1',
    receiptPrefix: 'RC-A1',
    paymentPrefix: 'PY-A1',
    exchangePrefix: 'EX-A1',
  ),
  BusinessUser(
    id: 'B',
    name: 'الموزع الأول',
    role: UserRole.distributor,
    warehouse: 'مخزن الدباب',
    cashbox: 'صندوق الدباب',
    salesPrefix: 'B1',
    receiptPrefix: 'RC-B1',
    paymentPrefix: 'PY-B1',
    exchangePrefix: 'EX-B1',
  ),
  BusinessUser(
    id: 'C',
    name: 'الموزع الثاني',
    role: UserRole.distributor,
    warehouse: 'مخزن محمد قيس',
    cashbox: 'صندوق محمد قيس',
    salesPrefix: 'C1',
    receiptPrefix: 'RC-C1',
    paymentPrefix: 'PY-C1',
    exchangePrefix: 'EX-C1',
  ),
];

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    runApp(MohasebApp(store: await BusinessData.load()));
  } catch (error) {
    runApp(_StartupErrorApp(error: error));
  }
}

enum UserRole { admin, distributor }

class BusinessUser {
  const BusinessUser({
    required this.id,
    required this.name,
    required this.role,
    required this.warehouse,
    required this.cashbox,
    required this.salesPrefix,
    required this.receiptPrefix,
    required this.paymentPrefix,
    required this.exchangePrefix,
  });

  final String id;
  final String name;
  final UserRole role;
  final String warehouse;
  final String cashbox;
  final String salesPrefix;
  final String receiptPrefix;
  final String paymentPrefix;
  final String exchangePrefix;

  bool get isAdmin => role == UserRole.admin;
  bool get isDistributor => role == UserRole.distributor;
}

class BusinessData extends ChangeNotifier {
  BusinessData._(this._preferences);

  final SharedPreferences _preferences;
  final List<Map<String, dynamic>> documents = [];
  final List<Map<String, dynamic>> products = [];
  final List<Map<String, dynamic>> customers = [];
  final List<Map<String, dynamic>> accounts = [];
  final List<Map<String, dynamic>> notifications = [];
  final Map<String, Map<String, dynamic>> syncRegistry = {};
  final Map<String, dynamic> settings = {
    'managerPhone': '',
    'cloudUrl': '',
    'cloudToken': '',
    'rates': <String, dynamic>{},
  };
  final List<Map<String, dynamic>> pendingOperations = [];
  final Map<String, int> sequences = {};
  String cursor = '';
  bool syncing = false;
  bool online = false;
  String? syncError;

  List<String> get pendingIds =>
      pendingOperations.map((operation) => operation['id'] as String).toList();

  static Future<BusinessData> load() async {
    final preferences = await SharedPreferences.getInstance();
    final result = BusinessData._(preferences);
    final raw = preferences.getString(_databaseKey);
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('قاعدة بيانات التطبيق غير صالحة.');
      }
      result.documents.addAll(_mapList(decoded['documents']));
      result.products.addAll(_mapList(decoded['products']));
      result.customers.addAll(_mapList(decoded['customers']));
      result.accounts.addAll(_mapList(decoded['accounts']));
      result.notifications.addAll(_mapList(decoded['notifications']));
      final registry = decoded['syncRegistry'];
      if (registry is Map) {
        for (final entry in registry.entries) {
          if (entry.value is Map) {
            result.syncRegistry[entry.key.toString()] =
                Map<String, dynamic>.from(entry.value as Map);
          }
        }
      }
      final savedOperations = decoded['pendingOperations'];
      if (savedOperations is List) {
        result.pendingOperations.addAll(_mapList(savedOperations));
      } else {
        final legacyPending =
            (decoded['pendingIds'] as List<dynamic>? ?? const [])
                .whereType<String>()
                .toSet();
        result.pendingOperations.addAll(
          result.documents
              .where((document) => legacyPending.contains(document['id']))
              .map(
                (document) => {
                  'id': document['id'],
                  'entity': 'document',
                  'data': document,
                },
              ),
        );
      }
      result.settings.addAll(
        decoded['settings'] is Map<String, dynamic>
            ? decoded['settings'] as Map<String, dynamic>
            : const <String, dynamic>{},
      );
      result.sequences.addAll(
        (decoded['sequences'] as Map<String, dynamic>? ?? const {}).map(
          (key, value) => MapEntry(key, (value as num).toInt()),
        ),
      );
      result.cursor = decoded['cursor'] as String? ?? '';
      for (final document in result.documents) {
        if (!_hasValidHash(document)) {
          throw const FormatException(
            'تعذر التحقق من سلامة أحد المستندات المحفوظة.',
          );
        }
      }
    } else {
      await result._migrateLegacyInvoices();
      await result._persist();
    }
    return result;
  }

  static List<Map<String, dynamic>> _mapList(dynamic value) {
    if (value is! List) return [];
    return value.whereType<Map<String, dynamic>>().toList();
  }

  Future<void> _migrateLegacyInvoices() async {
    final raw = _preferences.getString(_legacyInvoicesKey);
    if (raw == null || raw.isEmpty) return;
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('صيغة الفواتير القديمة غير صالحة.');
    }
    for (final item in decoded.whereType<Map<String, dynamic>>()) {
      final number = item['number'] as String? ?? '';
      final warehouse = item['branch'] as String? ?? _warehouses.first;
      final user = _users.firstWhere(
        (candidate) =>
            candidate.warehouse == warehouse ||
            number.startsWith(candidate.salesPrefix),
        orElse: () => _users.first,
      );
      final lines = _mapList(item['lines'])
          .map(
            (line) => {
              'name': line['name'] ?? '',
              'quantity': line['quantity'] ?? 0,
              'freeQuantity': line['freeQuantity'] ?? 0,
              'price': line['price'] ?? 0,
            },
          )
          .toList();
      final amount = lines.fold<double>(
        0,
        (sum, line) =>
            sum +
            ((line['quantity'] as num).toDouble() *
                (line['price'] as num).toDouble()),
      );
      final document = <String, dynamic>{
        'id':
            'legacy-${number.isEmpty ? DateTime.now().microsecondsSinceEpoch : number}',
        'number': number,
        'type': 'sale',
        'userId': user.id,
        'userName': user.name,
        'warehouse': warehouse,
        'cashbox': user.cashbox,
        'createdAt': item['createdAt'] ?? DateTime.now().toIso8601String(),
        'amount': amount,
        'currency': 'YER_OLD',
        'payment': 'cash',
        'description': 'فاتورة سابقة',
        'lines': lines,
        'cashEntries': [
          {
            'cashbox': user.cashbox,
            'currency': 'YER_OLD',
            'amount': amount,
          }
        ],
        'stockEntries': const [],
        'customerPhone': '',
      };
      document['hash'] = _documentHash(document);
      documents.add(document);
      pendingOperations.add({
        'id': document['id'],
        'entity': 'document',
        'data': document,
      });
    }
  }

  static dynamic _canonicalize(dynamic value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return {
        for (final key in keys) key: _canonicalize(value[key]),
      };
    }
    if (value is List) return value.map(_canonicalize).toList();
    return value;
  }

  static String _documentHash(Map<String, dynamic> document) {
    final content = Map<String, dynamic>.from(document)..remove('hash');
    return sha256
        .convert(utf8.encode(jsonEncode(_canonicalize(content))))
        .toString();
  }

  static bool _hasValidHash(Map<String, dynamic> document) {
    final stored = document['hash'];
    return stored is String && stored == _documentHash(document);
  }

  Future<void> _persist() async {
    final saved = await _preferences.setString(
      _databaseKey,
      jsonEncode({
        'documents': documents,
        'products': products,
        'customers': customers,
        'accounts': accounts,
        'notifications': notifications,
        'syncRegistry': syncRegistry,
        'settings': settings,
        'pendingOperations': pendingOperations,
        'sequences': sequences,
        'cursor': cursor,
      }),
    );
    if (!saved) throw Exception('تعذر حفظ البيانات على الجهاز.');
  }

  Future<String> nextNumber(String prefix) async {
    var previous = sequences[prefix] ?? 0;
    for (final document in documents) {
      final number = document['number'] as String? ?? '';
      if (!number.startsWith('$prefix-')) continue;
      final suffix = int.tryParse(number.substring(prefix.length + 1));
      if (suffix != null && suffix > previous) previous = suffix;
    }
    final next = previous + 1;
    sequences[prefix] = next;
    await _persist();
    return '$prefix-${next.toString().padLeft(5, '0')}';
  }

  Future<Map<String, dynamic>> addDocument(
    Map<String, dynamic> values,
  ) async {
    final document = Map<String, dynamic>.from(values)
      ..['id'] = values['id'] ??
          '${values['userId']}-${DateTime.now().microsecondsSinceEpoch}';
    final owner = _firstOrNull(
      _users.where((user) => user.id == document['userId']),
    );
    if (owner == null ||
        (!owner.isAdmin &&
            (document['warehouse'] != owner.warehouse ||
                document['cashbox'] != owner.cashbox ||
                _mapList(document['cashEntries']).any(
                  (entry) => entry['cashbox'] != owner.cashbox,
                ) ||
                _mapList(document['stockEntries']).any(
                  (entry) => entry['warehouse'] != owner.warehouse,
                )))) {
      throw StateError(
          'لا يملك هذا المستخدم صلاحية الوصول إلى هذا المخزن أو الصندوق.');
    }
    final duplicateId = document['id'] as String;
    if (documents.any((item) => item['id'] == duplicateId) ||
        syncRegistry.containsKey(duplicateId)) {
      throw StateError('تم تسجيل هذه العملية مسبقًا ولا يسمح بتكرارها.');
    }
    document['hash'] = _documentHash(document);
    documents.insert(0, document);
    final operation = {
      'id': document['id'],
      'entity': 'document',
      'data': document,
    };
    syncRegistry[document['id'] as String] = {
      'synced': false,
      'at': document['createdAt'],
      'hash': document['hash'],
    };
    notifications.insert(0, {
      'title': _documentName(document['type'] as String? ?? ''),
      'body': '${document['number']} — ${document['userName']}',
      'time': document['createdAt'],
      'read': false,
    });
    pendingOperations.add(operation);
    try {
      await _persist();
    } catch (_) {
      documents.remove(document);
      pendingOperations.remove(operation);
      rethrow;
    }
    notifyListeners();
    unawaited(sync());
    return document;
  }

  Future<void> saveProduct(Map<String, dynamic> product) async {
    final index = products.indexWhere((item) => item['id'] == product['id']);
    final previous =
        index < 0 ? null : Map<String, dynamic>.from(products[index]);
    if (index < 0) {
      products.add(product);
    } else {
      products[index] = product;
    }
    final operation = {
      'id': 'product-${product['id']}-${DateTime.now().microsecondsSinceEpoch}',
      'entity': 'product',
      'data': product,
    };
    pendingOperations.add(operation);
    try {
      await _persist();
    } catch (_) {
      if (index < 0) {
        products.remove(product);
      } else {
        products[index] = previous!;
      }
      pendingOperations.remove(operation);
      rethrow;
    }
    notifyListeners();
    unawaited(sync());
  }

  Future<void> saveSettings(Map<String, dynamic> values) async {
    final previous = Map<String, dynamic>.from(settings);
    settings.addAll(values);
    try {
      await _persist();
    } catch (_) {
      settings
        ..clear()
        ..addAll(previous);
      rethrow;
    }
    notifyListeners();
  }

  Future<void> saveCustomer(Map<String, dynamic> customer) async {
    final index = customers.indexWhere((item) => item['id'] == customer['id']);
    if (index < 0) {
      customers.add(customer);
    } else {
      customers[index] = customer;
    }
    await _persist();
    notifyListeners();
  }

  double customerBalance(String customerId, String currency) {
    var balance = 0.0;
    for (final account in accounts) {
      if (account['customerId'] == customerId &&
          account['currency'] == currency) {
        balance += (account['amount'] as num?)?.toDouble() ?? 0;
      }
    }
    return balance;
  }

  Future<void> addAccountEntry(Map<String, dynamic> entry) async {
    final customerId = entry['customerId'] as String;
    final customer =
        customers.where((item) => item['id'] == customerId).firstOrNull;
    if (customer == null) throw StateError('العميل غير موجود.');
    accounts.insert(0, entry);
    final documentId = 'account-${DateTime.now().microsecondsSinceEpoch}';
    final document = <String, dynamic>{
      'id': documentId,
      'number': entry['number'],
      'type': 'account',
      'userId': entry['userId'],
      'userName': entry['userName'],
      'warehouse': entry['warehouse'],
      'cashbox': entry['cashbox'],
      'createdAt': entry['createdAt'],
      'amount': (entry['amount'] as num).toDouble().abs(),
      'currency': entry['currency'],
      'description': entry['description'],
      'lines': const [],
      'cashEntries': const [],
      'stockEntries': const [],
    };
    document['hash'] = _documentHash(document);
    documents.insert(0, document);
    final operation = <String, dynamic>{
      'id': documentId,
      'entity': 'document',
      'data': document,
    };
    pendingOperations.add(operation);
    syncRegistry[documentId] = {
      'synced': false,
      'at': entry['createdAt'],
      'hash': document['hash'],
    };
    notifications.insert(0, {
      'title': 'حركة حساب عميل',
      'body': '${customer['name']} — ${entry['description']}',
      'time': entry['createdAt'],
      'read': false,
    });
    await _persist();
    notifyListeners();
    unawaited(sync());
  }

  Future<void> exportBackup() async {
    final payload = {
      'version': _version,
      'exportedAt': DateTime.now().toIso8601String(),
      'state': {
        'documents': documents,
        'products': products,
        'customers': customers,
        'accounts': accounts,
        'notifications': notifications,
        'settings': settings,
        'pendingOperations': pendingOperations,
        'sequences': sequences,
        'syncRegistry': syncRegistry,
        'cursor': cursor,
      },
    };
    final directory = await getTemporaryDirectory();
    final file = File(
        '${directory.path}/mohaseb_v18_${DateTime.now().millisecondsSinceEpoch}.json');
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
      flush: true,
    );
    await SharePlus.instance.share(
      ShareParams(
        text: 'نسخة احتياطية لنظام محاسب برو',
        files: [XFile(file.path)],
      ),
    );
  }

  Future<void> saveRates(Map<String, double> rates) async {
    final previous = settings['rates'];
    final operation = {
      'id': 'rates-${DateTime.now().microsecondsSinceEpoch}',
      'entity': 'rates',
      'data': rates,
    };
    settings['rates'] = rates;
    pendingOperations.add(operation);
    try {
      await _persist();
    } catch (_) {
      settings['rates'] = previous;
      pendingOperations.remove(operation);
      rethrow;
    }
    notifyListeners();
    unawaited(sync());
  }

  double cashBalance(String cashbox, String currency) {
    var balance = 0.0;
    for (final document in documents) {
      for (final entry in _mapList(document['cashEntries'])) {
        if (entry['cashbox'] == cashbox && entry['currency'] == currency) {
          balance += (entry['amount'] as num?)?.toDouble() ?? 0;
        }
      }
    }
    return balance;
  }

  double stockBalance(String warehouse, String productName) {
    var balance = 0.0;
    for (final document in documents) {
      for (final entry in _mapList(document['stockEntries'])) {
        if (entry['warehouse'] == warehouse && entry['name'] == productName) {
          balance += (entry['quantity'] as num?)?.toDouble() ?? 0;
        }
      }
    }
    return balance;
  }

  Future<void> sync() async {
    if (syncing) return;
    final endpoint = (settings['cloudUrl'] as String? ?? '').trim();
    if (endpoint.isEmpty) {
      if (online || syncError != null) {
        online = false;
        syncError = null;
        notifyListeners();
      }
      return;
    }
    syncing = true;
    syncError = null;
    notifyListeners();
    final pendingBeforeSync =
        List<Map<String, dynamic>>.from(pendingOperations);
    final cursorBeforeSync = cursor;
    try {
      final uri = Uri.parse(endpoint);
      if (uri.scheme != 'https' && !_isLoopback(uri.host)) {
        throw const FormatException('يجب استخدام رابط HTTPS آمن للمزامنة.');
      }
      final pending = List<Map<String, dynamic>>.from(pendingOperations);
      final headers = <String, String>{'content-type': 'application/json'};
      final token = (settings['cloudToken'] as String? ?? '').trim();
      if (token.isNotEmpty) headers['authorization'] = 'Bearer $token';
      final response = await http
          .post(
            uri,
            headers: headers,
            body: jsonEncode({'cursor': cursor, 'operations': pending}),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'خادم المزامنة أعاد HTTP ${response.statusCode}.',
          uri: uri,
        );
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('استجابة المزامنة غير صالحة.');
      }
      final accepted = decoded['acceptedIds'];
      if (accepted is! List) {
        throw const FormatException(
          'استجابة الخادم لا تتضمن acceptedIds لتأكيد الحفظ.',
        );
      }
      final acceptedIds = accepted.whereType<String>().toSet();
      pendingOperations.removeWhere(
        (operation) => acceptedIds.contains(operation['id']),
      );
      for (final id in acceptedIds) {
        final record = syncRegistry[id];
        if (record != null) record['synced'] = true;
      }
      final changes = decoded['changes'];
      if (changes is List) {
        for (final change in changes.whereType<Map<String, dynamic>>()) {
          final entity = change['entity'];
          final data = change['data'];
          if (entity == 'document' && data is Map<String, dynamic>) {
            if (!_hasValidHash(data)) {
              throw const FormatException(
                'رفضت المزامنة مستندًا لا يجتاز فحص السلامة.',
              );
            }
            if (!documents.any((item) => item['id'] == data['id'])) {
              documents.insert(0, data);
            }
          } else if (entity == 'product' && data is Map<String, dynamic>) {
            final index =
                products.indexWhere((item) => item['id'] == data['id']);
            if (index < 0) {
              products.add(data);
            } else {
              products[index] = data;
            }
          } else if (entity == 'rates' && data is Map<String, dynamic>) {
            settings['rates'] = data;
          }
        }
      }
      cursor = decoded['cursor'] as String? ?? cursor;
      await _persist();
      online = true;
    } catch (error) {
      final currentOperations =
          List<Map<String, dynamic>>.from(pendingOperations);
      pendingOperations
        ..clear()
        ..addAll(pendingBeforeSync);
      for (final operation in currentOperations) {
        if (!pendingOperations.any((item) => item['id'] == operation['id'])) {
          pendingOperations.add(operation);
        }
      }
      cursor = cursorBeforeSync;
      online = false;
      syncError = error.toString();
    } finally {
      syncing = false;
      notifyListeners();
    }
  }
}

class MohasebApp extends StatelessWidget {
  const MohasebApp({super.key, required this.store});

  final BusinessData store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'محاسب برو السحابي',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: _blue),
        appBarTheme: const AppBarTheme(
          backgroundColor: _blue,
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: false,
        ),
        scaffoldBackgroundColor: const Color(0xFFF4F7FB),
        useMaterial3: true,
      ),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: LoginScreen(store: store),
      ),
    );
  }
}

class _StartupErrorApp extends StatelessWidget {
  const _StartupErrorApp({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) => MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('تعذر فتح قاعدة البيانات المحلية: $error'),
              ),
            ),
          ),
        ),
      );
}

class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key, required this.store});

  final BusinessData store;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF0D63A5), Color(0xFF163B63), Color(0xFFF4F7FB)],
            stops: [0, 0.42, 0.43],
          ),
        ),
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 28, 18, 18),
            children: [
              const Row(
                children: [
                  Icon(Icons.water_drop_rounded, color: Colors.white, size: 34),
                  SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'محاسب برو',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        '$_version · الماء والتوزيع',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 30),
              const Text(
                'اختر ملف العمل',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              for (final user in _users)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x16000000),
                        blurRadius: 12,
                        offset: Offset(0, 5),
                      ),
                    ],
                  ),
                  child: ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    leading: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: _blue.withOpacity(0.11),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Center(
                        child: Text(
                          user.id,
                          style: const TextStyle(
                            color: _blue,
                            fontWeight: FontWeight.w900,
                            fontSize: 18,
                          ),
                        ),
                      ),
                    ),
                    title: Text(
                      user.name,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      '${user.warehouse}\n${user.cashbox} · ${user.salesPrefix}',
                    ),
                    isThreeLine: true,
                    trailing: const CircleAvatar(
                      radius: 16,
                      backgroundColor: Color(0xFFEAF2F8),
                      child: Icon(Icons.arrow_back_ios_new,
                          size: 15, color: _blue),
                    ),
                    onTap: () => Navigator.of(context).pushReplacement(
                      MaterialPageRoute<void>(
                        builder: (_) => HomeScreen(store: store, user: user),
                      ),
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

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.store, required this.user});

  final BusinessData store;
  final BusinessUser user;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  late String _warehouse = widget.user.warehouse;
  Timer? _syncTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.addListener(_storeChanged);
    _syncTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => widget.store.sync(),
    );
    unawaited(widget.store.sync());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.store.removeListener(_storeChanged);
    _syncTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(widget.store.sync());
  }

  void _storeChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    final store = widget.store;
    final visibleDocuments = user.isAdmin
        ? store.documents
        : store.documents.where((doc) => doc['userId'] == user.id).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text('محاسب برو السحابي · ${user.name}'),
        actions: [
          _SyncBadge(store: store),
          IconButton(
            tooltip: 'تبديل الحساب',
            icon: const Icon(Icons.switch_account),
            onPressed: () => Navigator.of(context).pushReplacement(
              MaterialPageRoute<void>(
                builder: (_) => LoginScreen(store: store),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (user.isAdmin)
            _AdminSummary(store: store)
          else
            _DistributorSummary(store: store, user: user),
          Expanded(
            child: GridView.count(
              padding: const EdgeInsets.all(12),
              crossAxisCount: 2,
              childAspectRatio: 1.38,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              children: [
                _HomeCard(
                  title: 'فاتورة مبيعات',
                  icon: Icons.receipt_long,
                  onTap: () => _open(
                    SalesScreen(
                      store: store,
                      user: user,
                      warehouse: _warehouse,
                    ),
                  ),
                ),
                _HomeCard(
                  title: 'الفواتير والمستندات',
                  icon: Icons.list_alt,
                  onTap: () => _open(
                    DocumentsScreen(store: store, user: user),
                  ),
                ),
                _HomeCard(
                  title: 'سندات قبض وصرف',
                  icon: Icons.payments_outlined,
                  onTap: () => _open(
                    VoucherScreen(store: store, user: user),
                  ),
                ),
                _HomeCard(
                  title: 'مصارفة العملات',
                  icon: Icons.currency_exchange,
                  onTap: () => _open(
                    ExchangeScreen(store: store, user: user),
                  ),
                ),
                _HomeCard(
                  title: 'حركة الأصناف',
                  icon: Icons.inventory_2_outlined,
                  onTap: () => _open(
                    StockScreen(
                      store: store,
                      user: user,
                      warehouse: _warehouse,
                    ),
                  ),
                ),
                _HomeCard(
                  title: 'حركة الصناديق',
                  icon: Icons.account_balance_wallet_outlined,
                  onTap: () => _open(
                    CashboxesScreen(store: store, user: user),
                  ),
                ),
                _HomeCard(
                  title: 'العملاء والحسابات',
                  icon: Icons.people_alt_outlined,
                  onTap: () => _open(
                    CustomersScreen(store: store, user: user),
                  ),
                ),
                _HomeCard(
                  title:
                      'الإشعارات (${store.notifications.where((item) => item['read'] != true).length})',
                  icon: Icons.notifications_none_rounded,
                  onTap: () => _open(
                    NotificationsScreen(store: store),
                  ),
                ),
                if (user.isAdmin)
                  _HomeCard(
                    title: 'إدارة الأصناف والأسعار',
                    icon: Icons.sell_outlined,
                    onTap: () => _open(
                      ProductSettingsScreen(store: store),
                    ),
                  ),
                if (user.isAdmin)
                  _HomeCard(
                    title: 'العملات وإعدادات المدير والسحابة',
                    icon: Icons.settings_outlined,
                    onTap: () => _open(
                      SettingsScreen(store: store),
                    ),
                  ),
              ],
            ),
          ),
          if (user.isAdmin)
            _WarehouseBar(
              warehouse: _warehouse,
              onChanged: (value) => setState(() => _warehouse = value),
            )
          else
            Container(
              width: double.infinity,
              color: _blue,
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                '${user.warehouse} · ${user.cashbox} · ${user.salesPrefix}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(
                'المستندات: ${visibleDocuments.length} · معلّق للمزامنة: ${store.pendingIds.length}',
                style: const TextStyle(color: Colors.black54),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SyncBadge extends StatelessWidget {
  const _SyncBadge({required this.store});

  final BusinessData store;

  @override
  Widget build(BuildContext context) {
    final color = store.syncing
        ? Colors.amber
        : store.online
            ? Colors.lightGreenAccent
            : Colors.white70;
    return Tooltip(
      message: store.syncError ?? (store.online ? 'متصل' : 'غير متصل'),
      child: InkWell(
        onTap: () async {
          await store.sync();
          if (context.mounted && store.syncError != null) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('تعذرت المزامنة: ${store.syncError}')),
            );
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              Icon(
                store.syncing
                    ? Icons.sync
                    : store.online
                        ? Icons.cloud_done
                        : Icons.cloud_off,
                color: color,
                size: 20,
              ),
              const SizedBox(width: 4),
              Text(
                '${store.pendingIds.length}',
                style: TextStyle(color: color, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AdminSummary extends StatelessWidget {
  const _AdminSummary({required this.store});

  final BusinessData store;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 178,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        children: [
          for (final user in _users.skip(1))
            Card(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${user.name} (${user.id})',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(user.warehouse),
                    Text(
                      'فواتير: ${store.documents.where((doc) => doc['userId'] == user.id && doc['type'] == 'sale').length}',
                    ),
                    for (final currency in _currencies.keys)
                      Text(
                        '${currency == 'YER_OLD' ? 'صندوق' : 'رصيد'} $currency: '
                        '${_formatNumber(store.cashBalance(user.cashbox, currency))}',
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DistributorSummary extends StatelessWidget {
  const _DistributorSummary({required this.store, required this.user});

  final BusinessData store;
  final BusinessUser user;

  @override
  Widget build(BuildContext context) {
    final docs = store.documents.where((doc) => doc['userId'] == user.id);
    return Card(
      margin: const EdgeInsets.all(10),
      child: ListTile(
        leading: const Icon(Icons.store, color: _blue),
        title: Text(user.warehouse),
        subtitle: Text(
          '${user.cashbox} · ${_currencies.keys.map((currency) => '$currency ${_formatNumber(store.cashBalance(user.cashbox, currency))}').join(' · ')} · ${docs.length} مستند',
        ),
      ),
    );
  }
}

class _HomeCard extends StatelessWidget {
  const _HomeCard({
    required this.title,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 38, color: _blue),
              const SizedBox(height: 7),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      );
}

class _WarehouseBar extends StatelessWidget {
  const _WarehouseBar({required this.warehouse, required this.onChanged});

  final String warehouse;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final index = _warehouses.indexOf(warehouse);
    return Container(
      color: _blue,
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            tooltip: 'المخزن السابق',
            icon: const Icon(Icons.chevron_right, color: Colors.white),
            onPressed: () => onChanged(_warehouses[
                (index - 1 + _warehouses.length) % _warehouses.length]),
          ),
          Text(
            warehouse,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          IconButton(
            tooltip: 'المخزن التالي',
            icon: const Icon(Icons.chevron_left, color: Colors.white),
            onPressed: () =>
                onChanged(_warehouses[(index + 1) % _warehouses.length]),
          ),
        ],
      ),
    );
  }
}

class SalesScreen extends StatefulWidget {
  const SalesScreen({
    super.key,
    required this.store,
    required this.user,
    required this.warehouse,
  });

  final BusinessData store;
  final BusinessUser user;
  final String warehouse;

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  final _name = TextEditingController();
  final _quantity = TextEditingController();
  final _free = TextEditingController(text: '0');
  final _price = TextEditingController();
  final _discount = TextEditingController(text: '0');
  final _tax = TextEditingController(text: '0');
  final _phone = TextEditingController();
  final List<Map<String, dynamic>> _lines = [];
  String _currency = 'YER_OLD';
  String _payment = 'cash';
  String _cashbox = '';
  String? _selectedProductId;
  bool _saving = false;

  String get _warehouse =>
      widget.user.isAdmin ? widget.warehouse : widget.user.warehouse;

  List<Map<String, dynamic>> get _availableProducts => widget.store.products
      .where((item) =>
          item['warehouse'] == _warehouse &&
          (item['currency'] == _currency || widget.user.isAdmin))
      .toList();

  double get _subtotal => _lines.fold<double>(
        0,
        (sum, line) =>
            sum +
            ((line['quantity'] as num).toDouble() *
                (line['price'] as num).toDouble()),
      );

  double get _total {
    final discount = double.tryParse(_discount.text) ?? 0;
    final tax = double.tryParse(_tax.text) ?? 0;
    return (((_subtotal - discount).clamp(0, double.infinity)) *
            (1 + tax / 100))
        .toDouble();
  }

  @override
  void initState() {
    super.initState();
    _cashbox = widget.user.cashbox;
    if (widget.user.isAdmin) _cashbox = _cashboxes.first;
    _discount.addListener(_totalsChanged);
    _tax.addListener(_totalsChanged);
  }

  void _totalsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _name.dispose();
    _quantity.dispose();
    _free.dispose();
    _price.dispose();
    _discount.dispose();
    _tax.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _selectProduct(String? id) {
    _selectedProductId = id;
    final selected = _firstOrNull(
      widget.store.products.where((item) => item['id'] == id),
    );
    if (selected == null) return;
    _name.text = selected['name'] as String? ?? '';
    _price.text = (selected['price'] as num?)?.toString() ?? '';
    _currency = selected['currency'] as String? ?? _currency;
    setState(() {});
  }

  void _addLine() {
    final name = _name.text.trim();
    final quantity = double.tryParse(_quantity.text);
    final free = double.tryParse(_free.text) ?? 0;
    final price = double.tryParse(_price.text);
    final product = _firstOrNull(
      widget.store.products.where((item) => item['id'] == _selectedProductId),
    );
    if (name.isEmpty ||
        quantity == null ||
        quantity <= 0 ||
        free < 0 ||
        price == null ||
        price < 0 ||
        (!widget.user.isAdmin && product == null)) {
      _message('أدخل صنفًا وكمية وسعرًا صالحًا من قائمة الأصناف المعتمدة.');
      return;
    }
    if (product != null &&
        ((product['warehouse'] as String?) != _warehouse ||
            ((product['price'] as num).toDouble() != price &&
                !widget.user.isAdmin))) {
      _message('لا يمكن للموزع تغيير سعر الصنف أو مخزنه.');
      return;
    }
    setState(() {
      _lines.add({
        'name': name,
        'productId': product?['id'] ?? '',
        'quantity': quantity,
        'freeQuantity': free,
        'price': price,
      });
      _name.clear();
      _quantity.clear();
      _free.text = '0';
      _price.clear();
      _selectedProductId = null;
    });
  }

  Future<void> _save({bool isReturn = false}) async {
    if (_lines.isEmpty) {
      _message('أضف صنفًا واحدًا على الأقل.');
      return;
    }
    setState(() => _saving = true);
    try {
      final user = widget.user;
      final type = isReturn ? 'sale_return' : 'sale';
      final prefix = user.salesPrefix;
      final number = await widget.store.nextNumber(prefix);
      final amount = _total;
      final signedCash = isReturn ? -amount : amount;
      final stockSign = isReturn ? 1.0 : -1.0;
      final doc = await widget.store.addDocument({
        'number': number,
        'type': type,
        'userId': user.id,
        'userName': user.name,
        'warehouse': _warehouse,
        'cashbox': _cashbox,
        'createdAt': DateTime.now().toIso8601String(),
        'amount': amount,
        'currency': _currency,
        'payment': _payment,
        'discount': double.tryParse(_discount.text) ?? 0,
        'taxPercent': double.tryParse(_tax.text) ?? 0,
        'customerPhone': _phone.text.trim(),
        'lines': List<Map<String, dynamic>>.from(_lines),
        'cashEntries': _payment == 'cash'
            ? [
                {
                  'cashbox': _cashbox,
                  'currency': _currency,
                  'amount': signedCash,
                }
              ]
            : const [],
        'stockEntries': [
          for (final line in _lines)
            {
              'warehouse': _warehouse,
              'name': line['name'],
              'quantity': stockSign *
                  (((line['quantity'] as num).toDouble()) +
                      ((line['freeQuantity'] as num).toDouble())),
            }
        ],
        'description': isReturn ? 'مرتجع مبيعات' : 'فاتورة مبيعات',
      });
      if (!mounted) return;
      await _showDocumentActions(context, widget.store, user, doc);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _message('تعذر حفظ الفاتورة: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final products = _availableProducts;
    return Scaffold(
      appBar: AppBar(title: const Text('فاتورة مبيعات')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${widget.user.name} · $_warehouse · $_cashbox',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        DropdownButton<String>(
                          value: _currency,
                          items: _currencies.entries
                              .map((entry) => DropdownMenuItem(
                                    value: entry.key,
                                    child: Text(entry.key),
                                  ))
                              .toList(),
                          onChanged: (value) =>
                              setState(() => _currency = value ?? _currency),
                        ),
                      ],
                    ),
                    if (widget.user.isAdmin)
                      _cashboxDropdown(
                        _cashbox,
                        (value) => setState(() => _cashbox = value),
                      ),
                    if (products.isNotEmpty)
                      DropdownButtonFormField<String>(
                        value: _selectedProductId,
                        decoration: const InputDecoration(
                          labelText: 'الصنف المعتمد',
                          isDense: true,
                        ),
                        items: products
                            .map(
                              (item) => DropdownMenuItem<String>(
                                value: item['id'] as String,
                                child: Text(
                                  '${item['name']} · ${_formatNumber((item['price'] as num).toDouble())} ${item['currency']}',
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: _selectProduct,
                      ),
                    if (widget.user.isDistributor && products.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(8),
                        child: Text(
                            'لا توجد أصناف مسعّرة لهذا المخزن. اطلب من المدير إضافتها.'),
                      ),
                    TextField(
                      controller: _name,
                      decoration: const InputDecoration(
                        labelText: 'اسم الصنف',
                        isDense: true,
                      ),
                      readOnly: widget.user.isDistributor,
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(child: _numberField(_quantity, 'الكمية')),
                        const SizedBox(width: 6),
                        Expanded(child: _numberField(_free, 'مجاني')),
                        const SizedBox(width: 6),
                        Expanded(
                          child: _numberField(
                            _price,
                            'السعر',
                            readOnly: widget.user.isDistributor,
                          ),
                        ),
                        IconButton(
                          tooltip: 'إضافة الصنف',
                          onPressed: _addLine,
                          icon: const Icon(Icons.add_circle, color: _blue),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Expanded(child: _numberField(_discount, 'الخصم')),
                        const SizedBox(width: 8),
                        Expanded(child: _numberField(_tax, 'الضريبة %')),
                      ],
                    ),
                    TextField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'جوال العميل (اختياري لإرسال الفاتورة)',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 6),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'cash', label: Text('نقدي')),
                        ButtonSegment(value: 'credit', label: Text('آجل')),
                      ],
                      selected: {_payment},
                      onSelectionChanged: (value) =>
                          setState(() => _payment = value.first),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: _lines.isEmpty
                ? const Center(child: Text('أضف الأصناف إلى الفاتورة'))
                : ListView.builder(
                    itemCount: _lines.length,
                    itemBuilder: (context, index) {
                      final line = _lines[index];
                      return Card(
                        margin: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 3,
                        ),
                        child: ListTile(
                          title: Text(line['name'] as String),
                          subtitle: Text(
                            'كمية ${_formatNumber((line['quantity'] as num).toDouble())}'
                            ' · مجاني ${_formatNumber((line['freeQuantity'] as num).toDouble())}'
                            ' · السعر ${_formatNumber((line['price'] as num).toDouble())}',
                          ),
                          trailing: IconButton(
                            tooltip: 'إزالة قبل الحفظ',
                            icon: const Icon(Icons.remove_circle_outline),
                            onPressed: () =>
                                setState(() => _lines.removeAt(index)),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Text(
                    'الإجمالي: ${_formatNumber(_total)} $_currency',
                    style: const TextStyle(
                      color: _blue,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: _saving ? null : () => _save(),
                          child:
                              Text(_saving ? 'جارٍ الحفظ...' : 'حفظ الفاتورة'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: _saving ? null : () => _save(isReturn: true),
                        child: const Text('مرتجع'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class DocumentsScreen extends StatelessWidget {
  const DocumentsScreen({super.key, required this.store, required this.user});

  final BusinessData store;
  final BusinessUser user;

  @override
  Widget build(BuildContext context) {
    final docs = store.documents
        .where((doc) => user.isAdmin || doc['userId'] == user.id)
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('المستندات المحفوظة')),
      body: docs.isEmpty
          ? const Center(child: Text('لا توجد مستندات محفوظة.'))
          : ListView.builder(
              itemCount: docs.length,
              itemBuilder: (context, index) {
                final doc = docs[index];
                final type = doc['type'] as String? ?? '';
                return Card(
                  margin:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: ListTile(
                    leading: Icon(_documentIcon(type), color: _blue),
                    title: Text('${doc['number']} · ${_documentName(type)}'),
                    subtitle: Text(
                      '${doc['userName']} · ${doc['warehouse']} · ${doc['cashbox']}',
                    ),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${_formatNumber((doc['amount'] as num?)?.toDouble() ?? 0)} ${doc['currency']}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        if (store.pendingIds.contains(doc['id']))
                          const Text('بانتظار المزامنة',
                              style: TextStyle(fontSize: 11)),
                      ],
                    ),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => DocumentDetailScreen(
                          store: store,
                          user: user,
                          document: doc,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class DocumentDetailScreen extends StatefulWidget {
  const DocumentDetailScreen({
    super.key,
    required this.store,
    required this.user,
    required this.document,
  });

  final BusinessData store;
  final BusinessUser user;
  final Map<String, dynamic> document;

  @override
  State<DocumentDetailScreen> createState() => _DocumentDetailScreenState();
}

class _DocumentDetailScreenState extends State<DocumentDetailScreen> {
  final _receiptKey = GlobalKey();
  bool _printing = false;

  Future<void> _print() async {
    setState(() => _printing = true);
    try {
      final renderObject = _receiptKey.currentContext?.findRenderObject();
      if (renderObject is! RenderRepaintBoundary) {
        throw StateError('تعذر تجهيز الفاتورة للطباعة.');
      }
      final image = await renderObject.toImage(pixelRatio: 2.5);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) throw StateError('تعذر تحويل الفاتورة إلى صورة.');
        final decoded = img.decodeImage(data.buffer.asUint8List());
        if (decoded == null) throw StateError('تعذر قراءة صورة الفاتورة.');
        final profile = await CapabilityProfile.load();
        final generator = Generator(PaperSize.mm58, profile);
        final bytes = <int>[
          ...generator.image(img.copyResize(decoded, width: 384)),
          ...generator.feed(2),
          ...generator.cut(),
        ];
        if (!await PrintBluetoothThermal.writeBytes(bytes)) {
          throw StateError('لم تقبل الطابعة بيانات الفاتورة.');
        }
      } finally {
        image.dispose();
      }
      if (mounted) _message('أُرسلت الفاتورة إلى الطابعة.');
    } catch (error) {
      if (mounted) _message('تعذرت الطباعة: $error');
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final doc = widget.document;
    final lines = BusinessData._mapList(doc['lines']);
    return Scaffold(
      appBar: AppBar(
        title: Text('مستند ${doc['number']}'),
        actions: [
          IconButton(
            tooltip: 'طباعة حرارية',
            onPressed: _printing ? null : _print,
            icon: _printing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.print),
          ),
          if (doc['type'] == 'sale')
            IconButton(
              tooltip: 'إرسال للعميل عبر واتساب',
              onPressed: () => _launchCustomerWhatsApp(context, doc),
              icon: const Icon(Icons.share),
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Center(
          child: RepaintBoundary(
            key: _receiptKey,
            child: Container(
              width: 360,
              color: Colors.white,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'محاسب برو السحابي',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                  ),
                  const Divider(),
                  Text('رقم المستند: ${doc['number']}'),
                  Text('النوع: ${_documentName(doc['type'] as String? ?? '')}'),
                  Text('المستخدم: ${doc['userName']}'),
                  Text('المخزن: ${doc['warehouse']}'),
                  Text(
                      'التاريخ: ${_dateText(doc['createdAt'] as String? ?? '')}'),
                  const SizedBox(height: 12),
                  for (final line in lines)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            line['name'] as String? ?? '',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            '${_formatNumber((line['quantity'] as num?)?.toDouble() ?? 0)} × '
                            '${_formatNumber((line['price'] as num?)?.toDouble() ?? 0)} ${doc['currency']}',
                          ),
                          if (((line['freeQuantity'] as num?)?.toDouble() ??
                                  0) >
                              0)
                            Text('مجاني: ${line['freeQuantity']}'),
                          const Divider(height: 8),
                        ],
                      ),
                    ),
                  Text(
                      'طريقة الدفع: ${doc['payment'] == 'credit' ? 'آجل' : 'نقدي'}'),
                  Text(
                    'الإجمالي: ${_formatNumber((doc['amount'] as num?)?.toDouble() ?? 0)} ${doc['currency']}',
                    textAlign: TextAlign.left,
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  const Text('مستند محفوظ — لا يمكن تعديله أو حذفه.'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class VoucherScreen extends StatefulWidget {
  const VoucherScreen({super.key, required this.store, required this.user});

  final BusinessData store;
  final BusinessUser user;

  @override
  State<VoucherScreen> createState() => _VoucherScreenState();
}

class _VoucherScreenState extends State<VoucherScreen> {
  final _description = TextEditingController();
  final _amount = TextEditingController();
  final _lineDescription = TextEditingController();
  final _lineAmount = TextEditingController();
  final List<Map<String, dynamic>> _lines = [];
  String _kind = 'receipt';
  String _currency = 'YER_OLD';
  String _cashbox = '';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _cashbox = widget.user.cashbox;
  }

  @override
  void dispose() {
    _description.dispose();
    _amount.dispose();
    _lineDescription.dispose();
    _lineAmount.dispose();
    super.dispose();
  }

  void _addLine() {
    final amount = double.tryParse(_lineAmount.text);
    if (amount == null || amount <= 0 || _lineDescription.text.trim().isEmpty) {
      _message('أدخل بيان القيد ومبلغًا صالحًا.');
      return;
    }
    setState(() {
      _lines.add({
        'description': _lineDescription.text.trim(),
        'amount': amount,
        'currency': _currency,
      });
      _lineDescription.clear();
      _lineAmount.clear();
    });
  }

  Future<void> _save() async {
    if (_lines.isEmpty) {
      _message('أضف قيدًا واحدًا على الأقل.');
      return;
    }
    setState(() => _saving = true);
    try {
      final user = widget.user;
      final isReceipt = _kind == 'receipt';
      final prefix = isReceipt ? user.receiptPrefix : user.paymentPrefix;
      final number = await widget.store.nextNumber(prefix);
      final direction = isReceipt ? 1.0 : -1.0;
      final total = _lines.fold<double>(
        0,
        (sum, line) => sum + (line['amount'] as num).toDouble(),
      );
      final doc = await widget.store.addDocument({
        'number': number,
        'type': _kind,
        'userId': user.id,
        'userName': user.name,
        'warehouse': user.warehouse,
        'cashbox': _cashbox,
        'createdAt': DateTime.now().toIso8601String(),
        'amount': total,
        'currency': _currency,
        'description': _description.text.trim(),
        'lines': _lines,
        'cashEntries': [
          for (final line in _lines)
            {
              'cashbox': _cashbox,
              'currency': line['currency'],
              'amount': direction * (line['amount'] as num).toDouble(),
            }
        ],
        'stockEntries': const [],
      });
      if (!mounted) return;
      await _showDocumentActions(context, widget.store, user, doc);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _message('تعذر حفظ السند: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('سندات القبض والصرف')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'receipt', label: Text('قبض')),
              ButtonSegment(value: 'payment', label: Text('صرف')),
            ],
            selected: {_kind},
            onSelectionChanged: (selection) =>
                setState(() => _kind = selection.first),
          ),
          if (widget.user.isAdmin)
            _cashboxDropdown(
              _cashbox,
              (value) => setState(() => _cashbox = value),
            )
          else
            ListTile(title: const Text('الصندوق'), subtitle: Text(_cashbox)),
          DropdownButtonFormField<String>(
            value: _currency,
            decoration: const InputDecoration(labelText: 'عملة القيد'),
            items: _currencyItems(),
            onChanged: (value) =>
                setState(() => _currency = value ?? _currency),
          ),
          TextField(
            controller: _description,
            decoration: const InputDecoration(labelText: 'بيان السند'),
          ),
          const Divider(),
          TextField(
            controller: _lineDescription,
            decoration: const InputDecoration(labelText: 'بيان القيد'),
          ),
          Row(
            children: [
              Expanded(child: _numberField(_lineAmount, 'مبلغ القيد')),
              IconButton(
                onPressed: _addLine,
                icon: const Icon(Icons.add_circle, color: _blue),
              ),
            ],
          ),
          for (var index = 0; index < _lines.length; index++)
            ListTile(
              title: Text(_lines[index]['description'] as String),
              subtitle: Text(
                  '${_lines[index]['currency']} · ${_lines[index]['amount']}'),
              trailing: IconButton(
                onPressed: () => setState(() => _lines.removeAt(index)),
                icon: const Icon(Icons.remove_circle_outline),
              ),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ السند'),
          ),
        ],
      ),
    );
  }
}

class ExchangeScreen extends StatefulWidget {
  const ExchangeScreen({super.key, required this.store, required this.user});

  final BusinessData store;
  final BusinessUser user;

  @override
  State<ExchangeScreen> createState() => _ExchangeScreenState();
}

class _ExchangeScreenState extends State<ExchangeScreen> {
  final _sourceAmount = TextEditingController();
  final _targetAmount = TextEditingController();
  String _sourceCurrency = 'YER_OLD';
  String _targetCurrency = 'SAR';
  late String _sourceCashbox = widget.user.cashbox;
  late String _targetCashbox = widget.user.cashbox;
  bool _saving = false;

  @override
  void dispose() {
    _sourceAmount.dispose();
    _targetAmount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final source = double.tryParse(_sourceAmount.text);
    final target = double.tryParse(_targetAmount.text);
    if (source == null || source <= 0 || target == null || target <= 0) {
      _message('أدخل مبلغي المصارفة بشكل صحيح.');
      return;
    }
    setState(() => _saving = true);
    try {
      final user = widget.user;
      final number = await widget.store.nextNumber(user.exchangePrefix);
      final doc = await widget.store.addDocument({
        'number': number,
        'type': 'exchange',
        'userId': user.id,
        'userName': user.name,
        'warehouse': user.warehouse,
        'cashbox': _sourceCashbox,
        'createdAt': DateTime.now().toIso8601String(),
        'amount': source,
        'currency': _sourceCurrency,
        'targetAmount': target,
        'targetCurrency': _targetCurrency,
        'description': 'مصارفة عملات',
        'lines': const [],
        'cashEntries': [
          {
            'cashbox': _sourceCashbox,
            'currency': _sourceCurrency,
            'amount': -source,
          },
          {
            'cashbox': _targetCashbox,
            'currency': _targetCurrency,
            'amount': target,
          },
        ],
        'stockEntries': const [],
      });
      if (!mounted) return;
      await _showDocumentActions(context, widget.store, user, doc);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _message('تعذرت المصارفة: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('مصارفة العملات · EX')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (widget.user.isAdmin)
            _cashboxDropdown(
              _sourceCashbox,
              (value) => setState(() => _sourceCashbox = value),
              label: 'الصندوق المصدر',
            )
          else
            ListTile(
                title: const Text('الصندوق'), subtitle: Text(_sourceCashbox)),
          Row(
            children: [
              Expanded(child: _numberField(_sourceAmount, 'المبلغ المصدر')),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _sourceCurrency,
                  decoration: const InputDecoration(labelText: 'العملة'),
                  items: _currencyItems(),
                  onChanged: (value) => setState(
                      () => _sourceCurrency = value ?? _sourceCurrency),
                ),
              ),
            ],
          ),
          const Icon(Icons.swap_vert, color: _blue, size: 36),
          if (widget.user.isAdmin)
            _cashboxDropdown(
              _targetCashbox,
              (value) => setState(() => _targetCashbox = value),
              label: 'الصندوق الهدف',
            ),
          Row(
            children: [
              Expanded(child: _numberField(_targetAmount, 'المبلغ المستلم')),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _targetCurrency,
                  decoration: const InputDecoration(labelText: 'العملة'),
                  items: _currencyItems(),
                  onChanged: (value) => setState(
                      () => _targetCurrency = value ?? _targetCurrency),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ المصارفة'),
          ),
        ],
      ),
    );
  }
}

class StockScreen extends StatefulWidget {
  const StockScreen({
    super.key,
    required this.store,
    required this.user,
    required this.warehouse,
  });

  final BusinessData store;
  final BusinessUser user;
  final String warehouse;

  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  final _name = TextEditingController();
  final _quantity = TextEditingController();
  String _kind = 'in';
  late String _warehouse =
      widget.user.isAdmin ? widget.warehouse : widget.user.warehouse;
  String? _targetWarehouse;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_storeChanged);
  }

  @override
  void dispose() {
    widget.store.removeListener(_storeChanged);
    _name.dispose();
    _quantity.dispose();
    super.dispose();
  }

  void _storeChanged() {
    if (mounted) setState(() {});
  }

  List<Map<String, dynamic>> _movementRows() {
    final documents = widget.store.documents
        .where((doc) => widget.user.isAdmin || doc['userId'] == widget.user.id)
        .toList()
      ..sort(
        (a, b) =>
            (a['createdAt'] as String).compareTo(b['createdAt'] as String),
      );
    final balances = <String, double>{};
    final rows = <Map<String, dynamic>>[];
    for (final document in documents) {
      for (final entry in BusinessData._mapList(document['stockEntries'])) {
        if (entry['warehouse'] != _warehouse) continue;
        final name = entry['name'] as String? ?? '';
        final quantity = (entry['quantity'] as num?)?.toDouble() ?? 0;
        balances[name] = (balances[name] ?? 0) + quantity;
        rows.add({
          'name': name,
          'date': document['createdAt'],
          'number': document['number'],
          'incoming': quantity > 0 ? quantity : 0,
          'outgoing': quantity < 0 ? -quantity : 0,
          'balance': balances[name],
        });
      }
    }
    return rows.reversed.toList();
  }

  Future<void> _exportMovements() async {
    final rows = _movementRows();
    final bytes = await _arabicStatementPdf(
      'حركة الأصناف · $_warehouse',
      const ['الصنف', 'التاريخ', 'المستند', 'وارد', 'منصرف', 'متاح'],
      [
        for (final row in rows)
          [
            row['name'].toString(),
            _dateText(row['date'] as String? ?? ''),
            row['number'].toString(),
            _formatNumber((row['incoming'] as num).toDouble()),
            _formatNumber((row['outgoing'] as num).toDouble()),
            _formatNumber((row['balance'] as num).toDouble()),
          ],
      ],
    );
    await Printing.sharePdf(bytes: bytes, filename: 'stock-movement.pdf');
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final quantity = double.tryParse(_quantity.text);
    if (name.isEmpty || quantity == null || quantity <= 0) {
      _message('أدخل اسم الصنف وكمية موجبة.');
      return;
    }
    if (_kind == 'transfer' &&
        (_targetWarehouse == null || _targetWarehouse == _warehouse)) {
      _message('اختر مخزنًا هدفًا مختلفًا.');
      return;
    }
    try {
      final user = widget.user;
      final prefix = '${user.salesPrefix}-ST';
      final number = await widget.store.nextNumber(prefix);
      final entries = <Map<String, dynamic>>[
        {
          'warehouse': _warehouse,
          'name': name,
          'quantity': _kind == 'in' ? quantity : -quantity,
        },
      ];
      if (_kind == 'transfer') {
        entries
          ..clear()
          ..addAll([
            {'warehouse': _warehouse, 'name': name, 'quantity': -quantity},
            {'warehouse': _targetWarehouse, 'name': name, 'quantity': quantity},
          ]);
      }
      await widget.store.addDocument({
        'number': number,
        'type': 'stock_$_kind',
        'userId': user.id,
        'userName': user.name,
        'warehouse': _warehouse,
        'cashbox': user.cashbox,
        'createdAt': DateTime.now().toIso8601String(),
        'amount': quantity,
        'currency': '',
        'description': _kind == 'in'
            ? 'وارد مخزني'
            : _kind == 'out'
                ? 'منصرف مخزني'
                : 'تحويل مخزني إلى $_targetWarehouse',
        'lines': [
          {'name': name, 'quantity': quantity, 'freeQuantity': 0, 'price': 0}
        ],
        'cashEntries': const [],
        'stockEntries': entries,
      });
      if (!mounted) return;
      _message(
          'تم حفظ الحركة. لا يمكن تعديل الحركة المعتمدة؛ سجّل حركة تصحيحية.');
      _name.clear();
      _quantity.clear();
    } catch (error) {
      if (mounted) _message('تعذر حفظ حركة المخزن: $error');
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final visibleWarehouses =
        widget.user.isAdmin ? _warehouses : [widget.user.warehouse];
    final names = <String>{
      ...widget.store.products
          .where((item) => item['warehouse'] == _warehouse)
          .map((item) => item['name'] as String? ?? ''),
      ...widget.store.documents
          .where(
              (doc) => widget.user.isAdmin || doc['userId'] == widget.user.id)
          .expand(
            (doc) => BusinessData._mapList(doc['stockEntries'])
                .where((entry) => entry['warehouse'] == _warehouse)
                .map((entry) => entry['name'] as String? ?? ''),
          ),
    }..remove('');
    return Scaffold(
      appBar: AppBar(
        title: const Text('حركة الأصناف'),
        actions: [
          IconButton(
            tooltip: 'تصدير PDF',
            onPressed: () async {
              try {
                await _exportMovements();
              } catch (error) {
                if (context.mounted) {
                  _message('تعذر تصدير PDF: $error');
                }
              }
            },
            icon: const Icon(Icons.picture_as_pdf),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  children: [
                    SegmentedButton<String>(
                      segments: [
                        const ButtonSegment(value: 'in', label: Text('وارد')),
                        const ButtonSegment(value: 'out', label: Text('منصرف')),
                        if (widget.user.isAdmin)
                          const ButtonSegment(
                            value: 'transfer',
                            label: Text('تحويل'),
                          ),
                      ],
                      selected: {_kind},
                      onSelectionChanged: (value) =>
                          setState(() => _kind = value.first),
                    ),
                    DropdownButtonFormField<String>(
                      value: _warehouse,
                      decoration: const InputDecoration(labelText: 'المخزن'),
                      items: visibleWarehouses
                          .map((name) =>
                              DropdownMenuItem(value: name, child: Text(name)))
                          .toList(),
                      onChanged: widget.user.isAdmin
                          ? (value) =>
                              setState(() => _warehouse = value ?? _warehouse)
                          : null,
                    ),
                    if (_kind == 'transfer' && widget.user.isAdmin)
                      DropdownButtonFormField<String>(
                        value: _targetWarehouse,
                        decoration:
                            const InputDecoration(labelText: 'المخزن المستلم'),
                        items: _warehouses
                            .where((name) => name != _warehouse)
                            .map((name) => DropdownMenuItem(
                                value: name, child: Text(name)))
                            .toList(),
                        onChanged: (value) =>
                            setState(() => _targetWarehouse = value),
                      ),
                    TextField(
                      controller: _name,
                      decoration: const InputDecoration(labelText: 'الصنف'),
                    ),
                    _numberField(_quantity, 'الكمية'),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: _save,
                      icon: const Icon(Icons.save),
                      label: const Text('حفظ الحركة'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                for (final name in names)
                  Builder(
                    builder: (context) {
                      final available =
                          widget.store.stockBalance(_warehouse, name);
                      final incoming = widget.store.documents
                          .expand((doc) =>
                              BusinessData._mapList(doc['stockEntries']))
                          .where((entry) =>
                              entry['warehouse'] == _warehouse &&
                              entry['name'] == name &&
                              (entry['quantity'] as num).toDouble() > 0)
                          .fold<double>(
                            0,
                            (sum, entry) =>
                                sum + (entry['quantity'] as num).toDouble(),
                          );
                      final outgoing = widget.store.documents
                          .expand((doc) =>
                              BusinessData._mapList(doc['stockEntries']))
                          .where((entry) =>
                              entry['warehouse'] == _warehouse &&
                              entry['name'] == name &&
                              (entry['quantity'] as num).toDouble() < 0)
                          .fold<double>(
                            0,
                            (sum, entry) =>
                                sum +
                                (entry['quantity'] as num).toDouble().abs(),
                          );
                      return Card(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 3),
                        child: ListTile(
                          title: Text(name),
                          subtitle: Text(
                            'وارد ${_formatNumber(incoming)} · منصرف ${_formatNumber(outgoing)}',
                          ),
                          trailing: Text(
                            'متاح ${_formatNumber(available)}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key, required this.store});

  final BusinessData store;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  @override
  void initState() {
    super.initState();
    widget.store.addListener(_storeChanged);
  }

  @override
  void dispose() {
    widget.store.removeListener(_storeChanged);
    super.dispose();
  }

  void _storeChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _markAll() async {
    for (final item in widget.store.notifications) {
      item['read'] = true;
    }
    await widget.store._persist();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.store.notifications;
    return Scaffold(
      appBar: AppBar(
        title: const Text('الإشعارات'),
        actions: [
          if (items.isNotEmpty)
            TextButton(
              onPressed: _markAll,
              child: const Text(
                'تحديد الكل مقروء',
                style: TextStyle(color: Colors.white),
              ),
            ),
        ],
      ),
      body: items.isEmpty
          ? const Center(child: Text('لا توجد إشعارات جديدة'))
          : ListView.builder(
              padding: const EdgeInsets.all(10),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                final unread = item['read'] != true;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  color: unread ? const Color(0xFFF1F7FC) : Colors.white,
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: unread ? _blue : const Color(0xFFE3EAF0),
                      foregroundColor: unread ? Colors.white : Colors.black54,
                      child: const Icon(Icons.notifications),
                    ),
                    title: Text(
                      item['title'] as String? ?? '',
                      style: TextStyle(
                        fontWeight:
                            unread ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                    subtitle: Text(item['body'] as String? ?? ''),
                    trailing: Text(
                      _dateText(item['time'] as String? ?? ''),
                      style: const TextStyle(
                        color: Colors.black54,
                        fontSize: 11,
                      ),
                    ),
                    onTap: () {
                      item['read'] = true;
                      widget.store._persist();
                      setState(() {});
                    },
                  ),
                );
              },
            ),
    );
  }
}

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key, required this.store, required this.user});

  final BusinessData store;
  final BusinessUser user;

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_storeChanged);
  }

  @override
  void dispose() {
    widget.store.removeListener(_storeChanged);
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _storeChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _addCustomer() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      _message('أدخل اسم العميل.');
      return;
    }
    final customer = <String, dynamic>{
      'id': 'customer-${DateTime.now().microsecondsSinceEpoch}',
      'name': name,
      'phone': _phone.text.trim(),
      'ownerId': widget.user.id,
      'createdAt': DateTime.now().toIso8601String(),
    };
    await widget.store.saveCustomer(customer);
    _name.clear();
    _phone.clear();
    if (mounted) _message('تم إضافة العميل.');
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final customers = widget.user.isAdmin
        ? widget.store.customers
        : widget.store.customers
            .where((item) => item['ownerId'] == widget.user.id)
            .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('العملاء والحسابات')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (sheetContext) => Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                MediaQuery.of(sheetContext).viewInsets.bottom + 16,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'عميل جديد',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _name,
                    decoration: const InputDecoration(
                      labelText: 'اسم العميل',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                  ),
                  TextField(
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'رقم الجوال',
                      prefixIcon: Icon(Icons.phone_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () async {
                        await _addCustomer();
                        if (sheetContext.mounted) {
                          Navigator.of(sheetContext).pop();
                        }
                      },
                      child: const Text('حفظ العميل'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('عميل جديد'),
      ),
      body: customers.isEmpty
          ? const Center(child: Text('لا يوجد عملاء مسجلون'))
          : ListView.builder(
              padding: const EdgeInsets.all(10),
              itemCount: customers.length,
              itemBuilder: (context, index) {
                final customer = customers[index];
                final balances = _currencies.keys
                    .map(
                      (currency) =>
                          '$currency ${_formatNumber(widget.store.customerBalance(customer['id'] as String, currency))}',
                    )
                    .join(' · ');
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: const CircleAvatar(
                      backgroundColor: Color(0xFFEAF2F8),
                      foregroundColor: _blue,
                      child: Icon(Icons.person_outline),
                    ),
                    title: Text(
                      customer['name'] as String? ?? '',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      '${customer['phone']} · $balances',
                    ),
                    trailing: const Icon(Icons.chevron_left),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => CustomerStatementScreen(
                          store: widget.store,
                          user: widget.user,
                          customer: customer,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class CustomerStatementScreen extends StatefulWidget {
  const CustomerStatementScreen({
    super.key,
    required this.store,
    required this.user,
    required this.customer,
  });

  final BusinessData store;
  final BusinessUser user;
  final Map<String, dynamic> customer;

  @override
  State<CustomerStatementScreen> createState() =>
      _CustomerStatementScreenState();
}

class _CustomerStatementScreenState extends State<CustomerStatementScreen> {
  final _amount = TextEditingController();
  final _description = TextEditingController();
  String _currency = 'YER_OLD';
  String _type = 'debit';

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amount = double.tryParse(_amount.text);
    if (amount == null || amount <= 0) {
      _message('أدخل مبلغًا موجبًا.');
      return;
    }
    final signed = _type == 'debit' ? amount : -amount;
    await widget.store.addAccountEntry({
      'id': 'account-${DateTime.now().microsecondsSinceEpoch}',
      'number': '${widget.user.id}-AC-${DateTime.now().millisecondsSinceEpoch}',
      'customerId': widget.customer['id'],
      'customerName': widget.customer['name'],
      'userId': widget.user.id,
      'userName': widget.user.name,
      'warehouse': widget.user.warehouse,
      'cashbox': widget.user.cashbox,
      'createdAt': DateTime.now().toIso8601String(),
      'amount': signed,
      'currency': _currency,
      'description': _description.text.trim().isEmpty
          ? (_type == 'debit' ? 'مدين' : 'تسوية دائن')
          : _description.text.trim(),
    });
    _amount.clear();
    _description.clear();
    if (mounted) _message('تم حفظ حركة الحساب.');
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final customerId = widget.customer['id'] as String;
    final entries = widget.store.accounts
        .where((item) => item['customerId'] == customerId)
        .toList();
    final balance = widget.store.customerBalance(customerId, _currency);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.customer['name'] as String? ?? 'كشف الحساب'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'debit', label: Text('مدين')),
                      ButtonSegment(value: 'credit', label: Text('تسوية دائن')),
                    ],
                    selected: {_type},
                    onSelectionChanged: (value) =>
                        setState(() => _type = value.first),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: _currency,
                    decoration: const InputDecoration(labelText: 'العملة'),
                    items: _currencyItems(),
                    onChanged: (value) =>
                        setState(() => _currency = value ?? _currency),
                  ),
                  _numberField(_amount, 'المبلغ'),
                  TextField(
                    controller: _description,
                    decoration: const InputDecoration(labelText: 'البيان'),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: _save,
                    child: const Text('حفظ حركة الحساب'),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'الرصيد الحالي: ${_formatNumber(balance)} $_currency',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: _blue,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          for (final entry in entries)
            Card(
              child: ListTile(
                title: Text(entry['description'] as String? ?? ''),
                subtitle: Text(
                  '${_dateText(entry['createdAt'] as String? ?? '')} · ${entry['currency']}',
                ),
                trailing: Text(
                  _formatNumber((entry['amount'] as num).toDouble()),
                  style: TextStyle(
                    color: (entry['amount'] as num).toDouble() >= 0
                        ? Colors.red.shade700
                        : Colors.green.shade700,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class CashboxesScreen extends StatelessWidget {
  const CashboxesScreen({super.key, required this.store, required this.user});

  final BusinessData store;
  final BusinessUser user;

  @override
  Widget build(BuildContext context) {
    final boxes = user.isAdmin ? _cashboxes : [user.cashbox];
    return Scaffold(
      appBar: AppBar(title: const Text('الصناديق والمحافظ')),
      body: ListView(
        children: [
          for (final box in boxes)
            Card(
              margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: ListTile(
                leading: const Icon(Icons.account_balance_wallet, color: _blue),
                title: Text(box),
                subtitle: Text(
                  _currencies.entries
                      .map(
                        (currency) =>
                            '${currency.key}: ${_formatNumber(store.cashBalance(box, currency.key))}',
                      )
                      .join(' · '),
                ),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => CashboxStatementScreen(
                      store: store,
                      user: user,
                      cashbox: box,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class CashboxStatementScreen extends StatelessWidget {
  const CashboxStatementScreen({
    super.key,
    required this.store,
    required this.user,
    required this.cashbox,
  });

  final BusinessData store;
  final BusinessUser user;
  final String cashbox;

  List<Map<String, dynamic>> _rows() {
    final docs = store.documents
        .where((doc) => user.isAdmin || doc['userId'] == user.id)
        .where((doc) => BusinessData._mapList(doc['cashEntries']).any(
              (entry) => entry['cashbox'] == cashbox,
            ))
        .toList()
      ..sort(
        (a, b) =>
            (a['createdAt'] as String).compareTo(b['createdAt'] as String),
      );
    final balances = <String, double>{};
    final rows = <Map<String, dynamic>>[];
    for (final doc in docs) {
      for (final entry in BusinessData._mapList(doc['cashEntries'])) {
        if (entry['cashbox'] != cashbox) continue;
        final currency = entry['currency'] as String? ?? '';
        final amount = (entry['amount'] as num?)?.toDouble() ?? 0;
        balances[currency] = (balances[currency] ?? 0) + amount;
        rows.add({
          'description':
              doc['description'] ?? _documentName(doc['type'] as String? ?? ''),
          'date': doc['createdAt'],
          'number': doc['number'],
          'currency': currency,
          'incoming': amount > 0 ? amount : 0,
          'outgoing': amount < 0 ? -amount : 0,
          'balance': balances[currency],
        });
      }
    }
    return rows.reversed.toList();
  }

  Future<void> _export(BuildContext context) async {
    final rows = _rows();
    final bytes = await _arabicStatementPdf(
      'كشف حركة $cashbox',
      const [
        'البيان',
        'التاريخ',
        'المستند',
        'العملة',
        'وارد',
        'منصرف',
        'الرصيد'
      ],
      [
        for (final row in rows)
          [
            row['description'].toString(),
            _dateText(row['date'] as String? ?? ''),
            row['number'].toString(),
            row['currency'].toString(),
            _formatNumber((row['incoming'] as num).toDouble()),
            _formatNumber((row['outgoing'] as num).toDouble()),
            _formatNumber((row['balance'] as num).toDouble()),
          ],
      ],
    );
    await Printing.sharePdf(
      bytes: bytes,
      filename: 'cashbox-statement.pdf',
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows();
    return Scaffold(
      appBar: AppBar(
        title: Text('كشف حركة $cashbox'),
        actions: [
          IconButton(
            tooltip: 'تصدير PDF',
            onPressed: () async {
              try {
                await _export(context);
              } catch (error) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('تعذر تصدير PDF: $error')),
                  );
                }
              }
            },
            icon: const Icon(Icons.picture_as_pdf),
          ),
        ],
      ),
      body: rows.isEmpty
          ? const Center(child: Text('لا توجد حركات لهذا الصندوق.'))
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SingleChildScrollView(
                child: DataTable(
                  columns: const [
                    DataColumn(label: Text('البيان')),
                    DataColumn(label: Text('التاريخ')),
                    DataColumn(label: Text('المستند')),
                    DataColumn(label: Text('العملة')),
                    DataColumn(label: Text('وارد')),
                    DataColumn(label: Text('منصرف')),
                    DataColumn(label: Text('الرصيد')),
                  ],
                  rows: [
                    for (final row in rows)
                      DataRow(
                        cells: [
                          DataCell(Text(row['description'].toString())),
                          DataCell(
                              Text(_dateText(row['date'] as String? ?? ''))),
                          DataCell(Text(row['number'].toString())),
                          DataCell(Text(row['currency'].toString())),
                          DataCell(Text(_formatNumber(
                              (row['incoming'] as num).toDouble()))),
                          DataCell(Text(_formatNumber(
                              (row['outgoing'] as num).toDouble()))),
                          DataCell(Text(_formatNumber(
                              (row['balance'] as num).toDouble()))),
                        ],
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}

class ProductSettingsScreen extends StatefulWidget {
  const ProductSettingsScreen({super.key, required this.store});

  final BusinessData store;

  @override
  State<ProductSettingsScreen> createState() => _ProductSettingsScreenState();
}

class _ProductSettingsScreenState extends State<ProductSettingsScreen> {
  final _name = TextEditingController();
  final _price = TextEditingController();
  String _currency = 'YER_OLD';
  String _warehouse = _warehouses.first;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_storeChanged);
  }

  @override
  void dispose() {
    widget.store.removeListener(_storeChanged);
    _name.dispose();
    _price.dispose();
    super.dispose();
  }

  void _storeChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final price = double.tryParse(_price.text);
    if (name.isEmpty || price == null || price < 0) {
      _message('أدخل اسم الصنف وسعرًا صالحًا.');
      return;
    }
    final product = {
      'id': '${_warehouse}_${name.toLowerCase().replaceAll(' ', '_')}',
      'name': name,
      'price': price,
      'currency': _currency,
      'warehouse': _warehouse,
    };
    try {
      await widget.store.saveProduct(product);
      _name.clear();
      _price.clear();
      if (mounted) _message('تم حفظ السعر المعتمد.');
    } catch (error) {
      _message('تعذر حفظ الصنف: $error');
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('إدارة الأصناف والأسعار')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'اسم الصنف')),
          _numberField(_price, 'السعر المعتمد'),
          DropdownButtonFormField<String>(
            value: _currency,
            decoration: const InputDecoration(labelText: 'العملة'),
            items: _currencyItems(),
            onChanged: (value) =>
                setState(() => _currency = value ?? _currency),
          ),
          DropdownButtonFormField<String>(
            value: _warehouse,
            decoration: const InputDecoration(labelText: 'المخزن'),
            items: _warehouses
                .map((name) => DropdownMenuItem(value: name, child: Text(name)))
                .toList(),
            onChanged: (value) =>
                setState(() => _warehouse = value ?? _warehouse),
          ),
          const SizedBox(height: 10),
          FilledButton(onPressed: _save, child: const Text('حفظ السعر')),
          const Divider(),
          for (final product in widget.store.products)
            ListTile(
              title: Text(product['name'] as String? ?? ''),
              subtitle:
                  Text('${product['warehouse']} · ${product['currency']}'),
              trailing:
                  Text(_formatNumber((product['price'] as num).toDouble())),
            ),
        ],
      ),
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.store});

  final BusinessData store;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final _phone = TextEditingController(
    text: widget.store.settings['managerPhone'] as String? ?? '',
  );
  late final _url = TextEditingController(
    text: widget.store.settings['cloudUrl'] as String? ?? '',
  );
  late final _token = TextEditingController(
    text: widget.store.settings['cloudToken'] as String? ?? '',
  );
  late final Map<String, TextEditingController> _rates = {
    for (final currency in _currencies.keys)
      currency: TextEditingController(
        text: ((widget.store.settings['rates'] as Map<String, dynamic>? ??
                    {})[currency] as num?)
                ?.toString() ??
            '',
      ),
  };
  bool _saving = false;

  @override
  void dispose() {
    _phone.dispose();
    _url.dispose();
    _token.dispose();
    for (final controller in _rates.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final url = _url.text.trim();
    if (url.isNotEmpty) {
      final uri = Uri.tryParse(url);
      if (uri == null ||
          !uri.hasAuthority ||
          (uri.scheme != 'https' && !_isLoopback(uri.host))) {
        _message('أدخل رابط HTTPS صالحًا لخادم المزامنة.');
        return;
      }
    }
    final rates = <String, double>{};
    for (final entry in _rates.entries) {
      final value = double.tryParse(entry.value.text);
      if (entry.value.text.trim().isNotEmpty && (value == null || value <= 0)) {
        _message('سعر الصرف ${entry.key} يجب أن يكون رقمًا موجبًا.');
        return;
      }
      if (value != null) rates[entry.key] = value;
    }
    setState(() => _saving = true);
    try {
      await widget.store.saveSettings({
        'managerPhone': _phone.text.trim(),
        'cloudUrl': url,
        'cloudToken': _token.text.trim(),
      });
      await widget.store.saveRates(rates);
      if (mounted) _message('تم حفظ إعدادات المدير والعملات والسحابة.');
    } catch (error) {
      if (mounted) _message('تعذر حفظ الإعدادات: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('إعدادات المدير والسحابة')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'رقم واتساب / جوال المدير العام',
              prefixIcon: Icon(Icons.phone),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'رابط نقطة مزامنة Delta API (HTTPS)',
              prefixIcon: Icon(Icons.cloud_outlined),
            ),
          ),
          TextField(
            controller: _token,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'رمز API (اختياري)',
              prefixIcon: Icon(Icons.key),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'عقد المزامنة: POST JSON إلى الرابط أعلاه، مع cursor وoperations؛ يجب أن تعيد الاستجابة acceptedIds وchanges وcursor.',
            style: TextStyle(color: Colors.black54),
          ),
          const Divider(height: 30),
          const Text(
            'أسعار الصرف',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          for (final entry in _currencies.entries)
            _numberField(
                _rates[entry.key]!, '${entry.value} مقابل العملة المرجعية'),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ الإعدادات'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              if ((widget.store.settings['cloudUrl'] as String? ?? '')
                  .isEmpty) {
                _message('أدخل رابط خادم المزامنة أولًا.');
                return;
              }
              await widget.store.sync();
              if (mounted) {
                _message(
                  widget.store.syncError == null
                      ? 'اكتملت محاولة المزامنة.'
                      : 'تعذرت المزامنة: ${widget.store.syncError}',
                );
              }
            },
            icon: const Icon(Icons.sync),
            label: const Text('مزامنة الآن'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              try {
                await widget.store.exportBackup();
                if (mounted) {
                  _message('تم تجهيز النسخة الاحتياطية للمشاركة.');
                }
              } catch (error) {
                if (mounted) _message('تعذر تصدير النسخة: $error');
              }
            },
            icon: const Icon(Icons.backup_outlined),
            label: const Text('تصدير نسخة احتياطية V18'),
          ),
        ],
      ),
    );
  }
}

Future<void> _showDocumentActions(
  BuildContext context,
  BusinessData store,
  BusinessUser user,
  Map<String, dynamic> document,
) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    builder: (context) => SafeArea(
      child: Wrap(
        children: [
          ListTile(
            title: Text(
              '${_documentName(document['type'] as String? ?? '')} ${document['number']} محفوظ',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: const Text('يمكن إرسال إشعار للمدير أو الفاتورة للعميل.'),
          ),
          ListTile(
            leading: const Icon(Icons.chat, color: Colors.green),
            title: const Text('إشعار المدير عبر WhatsApp'),
            onTap: () => Navigator.pop(context, 'manager_whatsapp'),
          ),
          ListTile(
            leading: const Icon(Icons.sms, color: _blue),
            title: const Text('إشعار المدير عبر SMS'),
            onTap: () => Navigator.pop(context, 'manager_sms'),
          ),
          if (document['type'] == 'sale' &&
              (document['customerPhone'] as String? ?? '').isNotEmpty)
            ListTile(
              leading: const Icon(Icons.send, color: Colors.green),
              title: const Text('إرسال الفاتورة للعميل عبر WhatsApp'),
              onTap: () => Navigator.pop(context, 'customer'),
            ),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == 'customer') {
    await _launchCustomerWhatsApp(context, document);
    return;
  }
  final phone = store.settings['managerPhone'] as String? ?? '';
  final number = _normalisePhone(phone);
  if (number.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text('أدخل رقم المدير من إعدادات المدير والسحابة.')),
    );
    return;
  }
  final box = document['cashbox'] as String? ?? user.cashbox;
  final currency = document['currency'] as String? ?? 'YER_OLD';
  final balance = store.cashBalance(box, currency);
  final message = [
    'إشعار محاسبي',
    'المستخدم: ${document['userName']}',
    'المستند: ${document['number']}',
    'العملية: ${_documentName(document['type'] as String? ?? '')}',
    'المبلغ: ${_formatNumber((document['amount'] as num?)?.toDouble() ?? 0)} $currency',
    'الصندوق: $box',
    'الرصيد الحالي: ${_formatNumber(balance)} $currency',
  ].join('\n');
  final uri = choice == 'manager_whatsapp'
      ? Uri.https('wa.me', '/$number', {'text': message})
      : Uri(
          scheme: 'sms',
          path: phone,
          queryParameters: {'body': message},
        );
  await _launchUri(context, uri);
}

Future<void> _launchCustomerWhatsApp(
  BuildContext context,
  Map<String, dynamic> document,
) async {
  final number = _normalisePhone(document['customerPhone'] as String? ?? '');
  if (number.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('لا يوجد رقم جوال صالح للعميل.')),
    );
    return;
  }
  final lines = BusinessData._mapList(document['lines']);
  final message = [
    'فاتورة ${document['number']}',
    for (final line in lines)
      '${line['name']}: ${line['quantity']} × ${line['price']}',
    'الإجمالي: ${_formatNumber((document['amount'] as num?)?.toDouble() ?? 0)} ${document['currency']}',
  ].join('\n');
  await _launchUri(
    context,
    Uri.https('wa.me', '/$number', {'text': message}),
  );
}

Future<void> _launchUri(BuildContext context, Uri uri) async {
  try {
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      throw StateError('لم يتوفر تطبيق مناسب لفتح الرابط.');
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر فتح تطبيق المراسلة: $error')),
      );
    }
  }
}

String _normalisePhone(String value) => value.replaceAll(RegExp(r'\D'), '');

T? _firstOrNull<T>(Iterable<T> values) {
  for (final value in values) {
    return value;
  }
  return null;
}

bool _isLoopback(String host) =>
    host == 'localhost' || host == '127.0.0.1' || host == '::1';

Future<Uint8List> _arabicStatementPdf(
  String title,
  List<String> headers,
  List<List<String>> rows,
) async {
  const width = 1200;
  const headerHeight = 190;
  const rowHeight = 52;
  const pageRows = 27;
  final pdf = pw.Document();
  final chunks = <List<List<String>>>[];
  if (rows.isEmpty) {
    chunks.add(const []);
  } else {
    for (var start = 0; start < rows.length; start += pageRows) {
      final end =
          start + pageRows < rows.length ? start + pageRows : rows.length;
      chunks.add(rows.sublist(start, end));
    }
  }
  for (final chunk in chunks) {
    final height = headerHeight + chunk.length * rowHeight;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawRect(
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      ui.Paint()..color = Colors.white,
    );

    void drawText(
      String text,
      double x,
      double y,
      double cellWidth, {
      required double fontSize,
      required bool bold,
      required Color color,
    }) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontFamily: 'Roboto',
            fontSize: fontSize,
            fontWeight: bold ? FontWeight.bold : FontWeight.normal,
            color: color,
          ),
        ),
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.center,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: cellWidth - 12);
      painter.paint(
        canvas,
        ui.Offset(x + (cellWidth - painter.width) / 2, y),
      );
    }

    drawText(
      title,
      0,
      36,
      width.toDouble(),
      fontSize: 34,
      bold: true,
      color: const Color(0xFF0D63A5),
    );
    final cellWidth = width / headers.length;
    for (var column = 0; column < headers.length; column++) {
      final x = width - (column + 1) * cellWidth;
      canvas.drawRect(
        ui.Rect.fromLTWH(x, 105, cellWidth, 58),
        ui.Paint()..color = const Color(0xFFE7F0F7),
      );
      drawText(
        headers[column],
        x,
        122,
        cellWidth,
        fontSize: 19,
        bold: true,
        color: Colors.black87,
      );
    }
    for (var rowIndex = 0; rowIndex < chunk.length; rowIndex++) {
      final y = headerHeight + rowIndex * rowHeight;
      final row = chunk[rowIndex];
      for (var column = 0; column < headers.length; column++) {
        final x = width - (column + 1) * cellWidth;
        if (rowIndex.isEven) {
          canvas.drawRect(
            ui.Rect.fromLTWH(
              x,
              y.toDouble(),
              cellWidth,
              rowHeight.toDouble(),
            ),
            ui.Paint()..color = const Color(0xFFF7F9FB),
          );
        }
        canvas.drawRect(
          ui.Rect.fromLTWH(
            x,
            (y + rowHeight - 1).toDouble(),
            cellWidth,
            1,
          ),
          ui.Paint()..color = const Color(0xFFD8E0E7),
        );
        drawText(
          column < row.length ? row[column] : '',
          x,
          (y + 15).toDouble(),
          cellWidth,
          fontSize: 17,
          bold: false,
          color: Colors.black87,
        );
      }
    }
    final image = await recorder.endRecording().toImage(width, height);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('تعذر تجهيز صورة كشف الحركة.');
      final bytes = data.buffer.asUint8List();
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (_) => pw.Center(
            child: pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.contain),
          ),
        ),
      );
    } finally {
      image.dispose();
    }
  }
  return pdf.save();
}

Widget _numberField(
  TextEditingController controller,
  String label, {
  bool readOnly = false,
}) =>
    TextField(
      controller: controller,
      readOnly: readOnly,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label, isDense: true),
    );

Widget _cashboxDropdown(
  String value,
  ValueChanged<String> onChanged, {
  String label = 'الصندوق',
}) =>
    DropdownButtonFormField<String>(
      value: _cashboxes.contains(value) ? value : _cashboxes.first,
      decoration: InputDecoration(labelText: label),
      items: _cashboxes
          .map((name) => DropdownMenuItem(value: name, child: Text(name)))
          .toList(),
      onChanged: (selected) {
        if (selected != null) onChanged(selected);
      },
    );

List<DropdownMenuItem<String>> _currencyItems() => _currencies.entries
    .map(
      (entry) => DropdownMenuItem(
        value: entry.key,
        child: Text('${entry.key} · ${entry.value}'),
      ),
    )
    .toList();

IconData _documentIcon(String type) => switch (type) {
      'sale' || 'sale_return' => Icons.receipt_long,
      'receipt' => Icons.call_received,
      'payment' => Icons.call_made,
      'exchange' => Icons.currency_exchange,
      _ => Icons.inventory_2,
    };

String _documentName(String type) => switch (type) {
      'sale' => 'فاتورة مبيعات',
      'sale_return' => 'مرتجع مبيعات',
      'receipt' => 'سند قبض',
      'payment' => 'سند صرف',
      'exchange' => 'مصارفة عملات',
      'stock_in' => 'وارد مخزني',
      'stock_out' => 'منصرف مخزني',
      'stock_transfer' => 'تحويل مخزني',
      _ => 'مستند',
    };

String _formatNumber(double value) {
  if (!value.isFinite) return '0';
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toStringAsFixed(2);
}

String _dateText(String value) {
  final date = DateTime.tryParse(value);
  if (date == null) return value;
  final local = date.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')} '
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}
