import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/accounting_models.dart';

class VoucherLine {
  const VoucherLine({
    required this.accountId,
    required this.amount,
    required this.description,
  });

  final String accountId;
  final double amount;
  final String description;
}

class ErpEngine extends ChangeNotifier {
  ErpEngine._();

  static final ErpEngine instance = ErpEngine._();

  static const _storageKey = 'mohaseb_v6_database';
  static const _defaultRates = <String, double>{
    'YER_OLD': 1,
    'YER_NEW': 0.35,
    'SAR': 140,
    'USD': 530,
  };
  static const currencyNames = <String, String>{
    'YER_OLD': 'ريال يمني قديم',
    'YER_NEW': 'ريال يمني جديد',
    'SAR': 'ريال سعودي',
    'USD': 'دولار أمريكي',
  };
  static const cashboxNames = <String>[
    'الصندوق الرئيسي',
    'صندوق الدباب',
    'صندوق محمد قيس',
    'جوالِي',
    'ون كاش',
    'جيب',
    'البدوي للصرافة',
  ];

  final List<String> warehouses = <String>[
    'المخزن الرئيسي',
    'مخزن الدباب',
    'مخزن محمد قيس',
  ];
  final List<AppUser> users = const [
    AppUser(
      id: 'A',
      name: 'المدير العام',
      prefix: 'A',
      role: 'ADMIN',
      allowedWarehouse: 'المخزن الرئيسي',
      allowedCashbox: 'الصندوق الرئيسي',
    ),
    AppUser(
      id: 'B',
      name: 'موزع الدباب',
      prefix: 'B',
      role: 'DISTRIBUTOR',
      allowedWarehouse: 'مخزن الدباب',
      allowedCashbox: 'صندوق الدباب',
    ),
    AppUser(
      id: 'C',
      name: 'موزع محمد قيس',
      prefix: 'C',
      role: 'DISTRIBUTOR',
      allowedWarehouse: 'مخزن محمد قيس',
      allowedCashbox: 'صندوق محمد قيس',
    ),
  ];

  final List<AccountModel> accounts = [];
  final List<ProductModel> products = [];
  final List<LedgerMovement> movements = [];
  final List<Map<String, dynamic>> documents = [];
  final List<Map<String, dynamic>> customers = [];
  final List<Map<String, dynamic>> pendingOperations = [];
  final Map<String, Map<String, dynamic>> syncRegistry = {};
  final Map<String, int> _sequences = {};

  String companyName = 'مؤسسة التوزيع التجارية';
  String managerPhone = '';
  String cloudApiUrl = '';
  String cloudApiToken = '';
  bool autoNotifyManager = false;
  String cursor = '';
  AppUser currentUser = const AppUser(
    id: 'A',
    name: 'المدير العام',
    prefix: 'A',
    role: 'ADMIN',
    allowedWarehouse: 'المخزن الرئيسي',
    allowedCashbox: 'الصندوق الرئيسي',
  );
  Map<String, double> exchangeRates = Map.of(_defaultRates);
  double totalSalesRevenue = 0;
  double totalCostOfGoodsSold = 0;
  double totalOperatingExpenses = 0;
  bool initialized = false;
  bool syncing = false;
  bool online = false;
  String? syncError;

  double get grossProfit => totalSalesRevenue - totalCostOfGoodsSold;
  double get netProfit => grossProfit - totalOperatingExpenses;
  int get unsyncedCount => pendingOperations.length;

  Future<void> init() async {
    if (initialized) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('صيغة البيانات المحفوظة غير صالحة.');
      }
      _load(decoded);
    } else {
      _seedDefaultData();
      await saveAll();
    }
    initialized = true;
    notifyListeners();
    if (cloudApiUrl.isNotEmpty) syncNow();
  }

  void _load(Map<String, dynamic> data) {
    companyName = data['companyName'] as String? ?? companyName;
    managerPhone = data['managerPhone'] as String? ?? '';
    cloudApiUrl =
        data['cloudApiUrl'] as String? ?? data['cloudUrl'] as String? ?? '';
    cloudApiToken =
        data['cloudApiToken'] as String? ?? data['cloudToken'] as String? ?? '';
    autoNotifyManager = data['autoNotifyManager'] as bool? ?? false;
    cursor = data['cursor'] as String? ?? '';
    final activeId = data['currentUserId'] as String? ?? 'A';
    currentUser = users.firstWhere(
      (user) => user.id == activeId,
      orElse: () => users.first,
    );
    final rates = data['exchangeRates'] ?? data['rates'];
    if (rates is Map) exchangeRates = _asDoubleMap(rates);
    final sequenceData = data['sequences'];
    if (sequenceData is Map) {
      _sequences.addAll({
        for (final entry in sequenceData.entries)
          entry.key.toString(): _number(entry.value).toInt(),
      });
    }

    accounts
      ..clear()
      ..addAll(_models(data['accounts'], AccountModel.fromJson));
    products
      ..clear()
      ..addAll(_models(data['products'], ProductModel.fromJson));
    movements
      ..clear()
      ..addAll(_models(data['movements'], LedgerMovement.fromJson));
    customers
      ..clear()
      ..addAll(_mapList(data['customers']));
    documents
      ..clear()
      ..addAll(_mapList(data['documents']));
    pendingOperations
      ..clear()
      ..addAll(_mapList(data['pendingOperations']));
    final rawRegistry = data['syncRegistry'];
    if (rawRegistry is Map) {
      syncRegistry
        ..clear()
        ..addAll({
          for (final entry in rawRegistry.entries)
            if (entry.value is Map)
              entry.key.toString():
                  Map<String, dynamic>.from(entry.value as Map),
        });
    }
    for (final document in documents) {
      if (document['hash'] != null && !verifyDocument(document)) {
        throw const FormatException('فشل التحقق من بصمة مستند محفوظ.');
      }
    }
    totalSalesRevenue =
        _number(data['totalSalesRevenue'] ?? data['salesRevenue']);
    totalCostOfGoodsSold =
        _number(data['totalCostOfGoodsSold'] ?? data['costOfGoodsSold']);
    totalOperatingExpenses =
        _number(data['totalOperatingExpenses'] ?? data['operatingExpenses']);
    if (accounts.isEmpty) _seedDefaultAccounts();
  }

  void _seedDefaultData() {
    _seedDefaultAccounts();
    products.clear();
    customers.clear();
    movements.clear();
    documents.clear();
    pendingOperations.clear();
    syncRegistry.clear();
    _sequences.clear();
    exchangeRates = Map.of(_defaultRates);
  }

  void _seedDefaultAccounts() {
    accounts
      ..clear()
      ..addAll([
        for (final cashbox in cashboxNames)
          for (final currency in currencyNames.keys)
            AccountModel(
              id: 'cash-${cashboxNames.indexOf(cashbox)}-$currency',
              name: cashbox,
              category: 'CASHBOX',
              currency: currency,
            ),
        AccountModel(
          id: 'system-expenses',
          name: 'المصروفات التشغيلية',
          category: 'EXPENSES',
        ),
      ]);
  }

  static List<T> _models<T>(
    dynamic value,
    T Function(Map<String, dynamic>) factory,
  ) {
    if (value is! List) return <T>[];
    return value.whereType<Map<String, dynamic>>().map(factory).toList();
  }

  static List<Map<String, dynamic>> _mapList(dynamic value) {
    if (value is! List) return <Map<String, dynamic>>[];
    return value.whereType<Map<String, dynamic>>().toList();
  }

  Future<void> saveAll() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setString(
      _storageKey,
      jsonEncode({
        'version': 18,
        'companyName': companyName,
        'managerPhone': managerPhone,
        'cloudApiUrl': cloudApiUrl,
        'cloudApiToken': cloudApiToken,
        'autoNotifyManager': autoNotifyManager,
        'currentUserId': currentUser.id,
        'exchangeRates': exchangeRates,
        'totalSalesRevenue': totalSalesRevenue,
        'totalCostOfGoodsSold': totalCostOfGoodsSold,
        'totalOperatingExpenses': totalOperatingExpenses,
        'accounts': accounts.map((item) => item.toJson()).toList(),
        'products': products.map((item) => item.toJson()).toList(),
        'movements': movements.map((item) => item.toJson()).toList(),
        'customers': customers,
        'documents': documents,
        'pendingOperations': pendingOperations,
        'syncRegistry': syncRegistry,
        'sequences': _sequences,
        'cursor': cursor,
      }),
    );
    if (!saved) throw Exception('تعذر حفظ قاعدة البيانات.');
    notifyListeners();
  }

  Future<void> selectUser(AppUser user) async {
    if (!users.any((item) => item.id == user.id)) {
      throw StateError('المستخدم غير معروف.');
    }
    currentUser = user;
    await saveAll();
  }

  Future<void> updateSettings({
    required String company,
    required String phone,
    required String apiUrl,
    required String apiToken,
    required bool autoNotify,
    required Map<String, double> rates,
  }) async {
    final uri = Uri.tryParse(apiUrl.trim());
    if (apiUrl.trim().isNotEmpty &&
        (uri == null ||
            !uri.hasAuthority ||
            (uri.scheme != 'https' && !_isLoopback(uri.host)))) {
      throw const FormatException('يجب أن يكون رابط الخادم HTTPS صالحًا.');
    }
    companyName = company.trim().isEmpty ? companyName : company.trim();
    managerPhone = phone.trim();
    cloudApiUrl = apiUrl.trim();
    cloudApiToken = apiToken.trim();
    autoNotifyManager = autoNotify;
    exchangeRates = Map.of(rates);
    await saveAll();
  }

  Future<void> saveProduct(ProductModel product) async {
    if (product.id.isEmpty || product.name.trim().isEmpty) {
      throw ArgumentError('معرّف الصنف واسمه مطلوبان.');
    }
    final index = products.indexWhere((item) => item.id == product.id);
    if (index < 0) {
      products.add(product);
    } else {
      products[index] = product;
    }
    pendingOperations.add({
      'id': 'product-${product.id}-${DateTime.now().microsecondsSinceEpoch}',
      'entity': 'product',
      'data': product.toJson(),
    });
    await saveAll();
    syncNow();
  }

  Future<void> saveCustomer({
    required String name,
    required String phone,
    String category = 'CUSTOMERS',
    String currency = 'YER_OLD',
  }) async {
    if (name.trim().isEmpty ||
        !const {'CUSTOMERS', 'SUPPLIERS'}.contains(category)) {
      throw ArgumentError('اسم الحساب ونوعه غير صالحين.');
    }
    final account = AccountModel(
      id: 'acc-${DateTime.now().microsecondsSinceEpoch}',
      name: name.trim(),
      category: category,
      currency: currency,
    );
    accounts.add(account);
    if (category == 'CUSTOMERS') {
      customers.add({
        'id': account.id,
        'name': account.name,
        'phone': phone.trim(),
        'ownerId': currentUser.id,
      });
    }
    pendingOperations.add({
      'id': 'account-${account.id}',
      'entity': 'account',
      'data': account.toJson(),
    });
    await saveAll();
    syncNow();
  }

  Future<AccountModel> addAccount({
    required String name,
    required String category,
    required String currency,
  }) async {
    if (name.trim().isEmpty ||
        !const {'CUSTOMERS', 'SUPPLIERS', 'CASHBOX', 'EXPENSES'}
            .contains(category) ||
        !currencyNames.containsKey(currency)) {
      throw ArgumentError('بيانات الحساب غير صالحة.');
    }
    if (category == 'CUSTOMERS' || category == 'SUPPLIERS') {
      await saveCustomer(
        name: name,
        phone: '',
        category: category,
        currency: currency,
      );
      return accounts.last;
    }
    final account = AccountModel(
      id: 'acc-${DateTime.now().microsecondsSinceEpoch}',
      name: name.trim(),
      category: category,
      currency: currency,
    );
    accounts.add(account);
    pendingOperations.add({
      'id': 'account-${account.id}',
      'entity': 'account',
      'data': account.toJson(),
    });
    await saveAll();
    syncNow();
    return account;
  }

  Future<void> postStockMovement({
    required ProductModel product,
    required String warehouse,
    required double quantity,
    required bool incoming,
  }) async {
    _assertWarehouseAccess(warehouse);
    if (quantity <= 0) throw ArgumentError('أدخل كمية موجبة.');
    final current = products.firstWhere((item) => item.id == product.id);
    final delta = incoming ? quantity : -quantity;
    if (delta < 0 && (current.warehouseQty[warehouse] ?? 0) < quantity) {
      throw StateError('الكمية المنصرفة أكبر من الرصيد المتاح.');
    }
    current.warehouseQty[warehouse] =
        (current.warehouseQty[warehouse] ?? 0) + delta;
    if (incoming) {
      current.warehouseIn[warehouse] =
          (current.warehouseIn[warehouse] ?? 0) + quantity;
    } else {
      current.warehouseOut[warehouse] =
          (current.warehouseOut[warehouse] ?? 0) + quantity;
    }
    final docNo = await generateDocNumber('ST');
    final date = DateTime.now().toIso8601String();
    await _commitDocument({
      'id': docNo,
      'number': docNo,
      'type': incoming ? 'stock_in' : 'stock_out',
      'userId': currentUser.id,
      'userName': currentUser.name,
      'warehouse': warehouse,
      'cashbox': currentUser.allowedCashbox,
      'createdAt': date,
      'amount': quantity,
      'currency': 'YER_OLD',
      'description': incoming ? 'وارد مخزني' : 'منصرف مخزني',
      'lines': [
        {
          'name': current.name,
          'quantity': quantity,
          'freeQuantity': 0,
          'price': 0
        }
      ],
      'cashEntries': const [],
      'stockEntries': [
        {'warehouse': warehouse, 'name': current.name, 'quantity': delta}
      ],
    }, const []);
    await saveAll();
  }

  Future<String> generateDocNumber(String docTypePrefix) async {
    final kind = docTypePrefix.isEmpty ? 'invoice' : docTypePrefix;
    final key = 'seq_${kind}_${currentUser.prefix}';
    final next = (_sequences[key] ?? 0) + 1;
    _sequences[key] = next;
    await saveAll();
    final serial = next.toString().padLeft(5, '0');
    if (docTypePrefix.isEmpty) {
      return '${currentUser.salesPrefix}-$serial';
    }
    return '$docTypePrefix-${currentUser.prefix}1-$serial';
  }

  AccountModel accountById(String id) =>
      accounts.firstWhere((account) => account.id == id);

  AccountModel cashboxByName(String name, String currency) {
    final existing = accounts.where(
      (account) =>
          account.category == 'CASHBOX' &&
          account.name == name &&
          account.currency == currency,
    );
    if (existing.isNotEmpty) return existing.first;
    final created = AccountModel(
      id: 'cash-${cashboxNames.contains(name) ? cashboxNames.indexOf(name) : name.hashCode}-$currency',
      name: name,
      category: 'CASHBOX',
      currency: currency,
    );
    accounts.add(created);
    return created;
  }

  Future<String> postInvoice({
    required bool isSale,
    required bool isReturn,
    required String warehouse,
    required AccountModel customer,
    required AccountModel cashbox,
    required String currency,
    required List<InvoiceLine> lines,
    required double discount,
    required double taxPercent,
    required double extraFees,
    required double paidAmount,
    required String notes,
  }) async {
    _assertAccess(warehouse, cashbox);
    if (lines.isEmpty) throw ArgumentError('يجب إضافة صنف واحد على الأقل.');
    if (!currencyNames.containsKey(currency)) {
      throw ArgumentError('العملة المحددة غير مدعومة.');
    }
    if (customer.currency != currency ||
        cashbox.category != 'CASHBOX' ||
        cashbox.currency != currency) {
      throw ArgumentError('عملة الحساب والصندوق يجب أن تطابق عملة الفاتورة.');
    }
    if (discount < 0 || taxPercent < 0 || extraFees < 0 || paidAmount < 0) {
      throw ArgumentError('لا يمكن أن تكون الخصومات أو المبالغ سالبة.');
    }
    for (final line in lines) {
      final product = products.where((item) => item.id == line.productId);
      if (product.isEmpty)
        throw StateError('الصنف ${line.productName} غير موجود.');
      if (line.qty <= 0 || line.freeQty < 0 || line.price < 0) {
        throw ArgumentError('تحقق من الكمية والسعر للصنف ${line.productName}.');
      }
      if (isSale &&
          !isReturn &&
          !currentUser.isAdmin &&
          line.price != product.first.salePrice) {
        throw StateError('لا يمكن للموزع تغيير سعر البيع المعتمد.');
      }
      if (isSale &&
          !isReturn &&
          product.first.warehouseQty[warehouse] != null &&
          product.first.warehouseQty[warehouse]! < line.qty + line.freeQty) {
        throw StateError('الرصيد المتاح غير كافٍ للصنف ${line.productName}.');
      }
    }

    final itemsTotal =
        lines.fold<double>(0, (sum, line) => sum + line.subtotal);
    final itemsCost =
        lines.fold<double>(0, (sum, line) => sum + line.totalCost);
    final discounted = itemsTotal - discount;
    if (discounted < 0) throw ArgumentError('الخصم أكبر من قيمة الأصناف.');
    final net = discounted + discounted * taxPercent / 100 + extraFees;
    if (paidAmount > net)
      throw ArgumentError('المبلغ المدفوع أكبر من صافي الفاتورة.');
    final remaining = net - paidAmount;
    final returnSign = isReturn ? -1.0 : 1.0;
    final docNo = await generateDocNumber(
      isSale ? (isReturn ? 'SR' : '') : (isReturn ? 'PR' : 'PU'),
    );
    final date = DateTime.now().toIso8601String();
    final stockOut = (isSale && !isReturn) || (!isSale && isReturn);
    for (final line in lines) {
      final product = products.firstWhere((item) => item.id == line.productId);
      final quantity = line.qty + line.freeQty;
      product.warehouseQty[warehouse] = (product.warehouseQty[warehouse] ?? 0) +
          (stockOut ? -quantity : quantity);
      if (stockOut) {
        product.warehouseOut[warehouse] =
            (product.warehouseOut[warehouse] ?? 0) + quantity;
      } else {
        product.warehouseIn[warehouse] =
            (product.warehouseIn[warehouse] ?? 0) + quantity;
      }
    }

    final rate = exchangeRates[currency] ?? 1;
    final baseNet = net * rate;
    final basePaid = paidAmount * rate;
    final baseRemaining = remaining * rate;
    final baseCost = itemsCost * rate;
    final partySign = isSale ? 1.0 : -1.0;
    customer.balance += returnSign * partySign * baseRemaining;
    cashbox.balance += returnSign * (isSale ? basePaid : -basePaid);
    if (isSale) {
      totalSalesRevenue += returnSign * baseNet;
      totalCostOfGoodsSold += returnSign * baseCost;
    }

    final movementsForDocument = <LedgerMovement>[
      LedgerMovement(
        id: '$docNo-${cashbox.id}',
        docNo: docNo,
        date: date,
        accountId: cashbox.id,
        accountName: cashbox.name,
        type: isSale ? 'SALE' : 'PURCHASE',
        description: notes.trim().isEmpty
            ? (isSale ? 'فاتورة مبيعات' : 'فاتورة مشتريات')
            : notes.trim(),
        inAmount: returnSign * (isSale ? paidAmount : 0),
        outAmount: returnSign * (isSale ? 0 : paidAmount),
        currency: currency,
      ),
      LedgerMovement(
        id: '$docNo-${customer.id}',
        docNo: docNo,
        date: date,
        accountId: customer.id,
        accountName: customer.name,
        type: isSale ? 'SALE' : 'PURCHASE',
        description: notes.trim().isEmpty
            ? (isSale ? 'رصيد فاتورة مبيعات' : 'رصيد فاتورة مشتريات')
            : notes.trim(),
        inAmount: returnSign * (isSale ? remaining : 0),
        outAmount: returnSign * (isSale ? 0 : remaining),
        currency: currency,
      ),
    ];
    movements.insertAll(0, movementsForDocument);
    final document = <String, dynamic>{
      'id': docNo,
      'number': docNo,
      'type': isSale
          ? (isReturn ? 'sale_return' : 'sale')
          : (isReturn ? 'purchase_return' : 'purchase'),
      'userId': currentUser.id,
      'userName': currentUser.name,
      'warehouse': warehouse,
      'cashbox': cashbox.name,
      'customerId': customer.id,
      'customerName': customer.name,
      'createdAt': date,
      'amount': net,
      'currency': currency,
      'payment': paidAmount >= net ? 'cash' : 'credit',
      'discount': discount,
      'taxPercent': taxPercent,
      'extraFees': extraFees,
      'paidAmount': paidAmount,
      'remaining': remaining,
      'notes': notes,
      'lines': lines.map((line) => line.toJson()).toList(),
      'cashEntries': [
        {
          'cashbox': cashbox.name,
          'currency': currency,
          'amount': returnSign * (isSale ? paidAmount : -paidAmount),
        }
      ],
      'stockEntries': [
        for (final line in lines)
          {
            'warehouse': warehouse,
            'name': line.productName,
            'quantity': (stockOut ? -1 : 1) * (line.qty + line.freeQty),
          }
      ],
    };
    await _commitDocument(document, movementsForDocument);
    await saveAll();
    return docNo;
  }

  Future<String> postVoucher({
    required bool isReceipt,
    required String currency,
    required AccountModel cashbox,
    required String description,
    required List<VoucherLine> lines,
  }) async {
    _assertAccess(currentUser.allowedWarehouse, cashbox);
    if (lines.isEmpty) throw ArgumentError('أضف قيدًا واحدًا على الأقل.');
    if (cashbox.currency != currency || !currencyNames.containsKey(currency)) {
      throw ArgumentError('عملة الصندوق لا تطابق عملة السند.');
    }
    final total = lines.fold<double>(0, (sum, line) => sum + line.amount);
    if (lines.any((line) => line.amount <= 0)) {
      throw ArgumentError('قيمة كل قيد يجب أن تكون أكبر من صفر.');
    }
    final lineAccounts =
        lines.map((line) => accountById(line.accountId)).toList();
    for (var index = 0; index < lines.length; index++) {
      if (lineAccounts[index].currency != currency) {
        throw ArgumentError(
          'عملة القيد لا تطابق عملة الحساب ${lineAccounts[index].name}.',
        );
      }
    }
    final docNo = await generateDocNumber(isReceipt ? 'RC' : 'PY');
    final date = DateTime.now().toIso8601String();
    final direction = isReceipt ? 1.0 : -1.0;
    cashbox.balance += direction * total;
    final documentMovements = <LedgerMovement>[];
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      final account = lineAccounts[index];
      final signedAccountChange = account.category == 'CUSTOMERS'
          ? -direction * line.amount
          : account.category == 'SUPPLIERS'
              ? direction * line.amount
              : direction * line.amount;
      account.balance += signedAccountChange;
      if (!isReceipt && account.category == 'EXPENSES') {
        totalOperatingExpenses += line.amount * (exchangeRates[currency] ?? 1);
      }
      documentMovements.add(
        LedgerMovement(
          id: '$docNo-${account.id}-$index',
          docNo: docNo,
          date: date,
          accountId: account.id,
          accountName: account.name,
          type: isReceipt ? 'RECEIPT' : 'PAYMENT',
          description: line.description.trim().isEmpty
              ? description
              : line.description.trim(),
          inAmount: signedAccountChange > 0 ? signedAccountChange : 0,
          outAmount: signedAccountChange < 0 ? -signedAccountChange : 0,
          currency: currency,
        ),
      );
    }
    documentMovements.add(
      LedgerMovement(
        id: '$docNo-${cashbox.id}',
        docNo: docNo,
        date: date,
        accountId: cashbox.id,
        accountName: cashbox.name,
        type: isReceipt ? 'RECEIPT' : 'PAYMENT',
        description: description,
        inAmount: isReceipt ? total : 0,
        outAmount: isReceipt ? 0 : total,
        currency: currency,
      ),
    );
    movements.insertAll(0, documentMovements);
    await _commitDocument({
      'id': docNo,
      'number': docNo,
      'type': isReceipt ? 'receipt' : 'payment',
      'userId': currentUser.id,
      'userName': currentUser.name,
      'warehouse': currentUser.allowedWarehouse,
      'cashbox': cashbox.name,
      'createdAt': date,
      'amount': total,
      'currency': currency,
      'description': description,
      'lines': [
        for (final line in lines)
          {
            'accountId': line.accountId,
            'amount': line.amount,
            'description': line.description,
          }
      ],
      'cashEntries': [
        {
          'cashbox': cashbox.name,
          'currency': currency,
          'amount': direction * total
        }
      ],
      'stockEntries': const [],
    }, documentMovements);
    await saveAll();
    return docNo;
  }

  Future<String> postCurrencyExchange({
    required AccountModel sourceCashbox,
    required String sourceCurrency,
    required double sourceAmount,
    required AccountModel targetCashbox,
    required String targetCurrency,
    required double targetAmount,
    required String notes,
  }) async {
    _assertAccess(currentUser.allowedWarehouse, sourceCashbox);
    _assertAccess(currentUser.allowedWarehouse, targetCashbox);
    if (!currencyNames.containsKey(sourceCurrency) ||
        !currencyNames.containsKey(targetCurrency) ||
        sourceCashbox.currency != sourceCurrency ||
        targetCashbox.currency != targetCurrency) {
      throw ArgumentError('عملة كل صندوق يجب أن تطابق عملة المصارفة.');
    }
    if (sourceAmount <= 0 || targetAmount <= 0) {
      throw ArgumentError('مبالغ المصارفة يجب أن تكون موجبة.');
    }
    final docNo = await generateDocNumber('EX');
    final date = DateTime.now().toIso8601String();
    sourceCashbox.balance -= sourceAmount;
    targetCashbox.balance += targetAmount;
    final entry = [
      LedgerMovement(
        id: '$docNo-source',
        docNo: docNo,
        date: date,
        accountId: sourceCashbox.id,
        accountName: sourceCashbox.name,
        type: 'EXCHANGE',
        description: notes,
        inAmount: 0,
        outAmount: sourceAmount,
        currency: sourceCurrency,
      ),
      LedgerMovement(
        id: '$docNo-target',
        docNo: docNo,
        date: date,
        accountId: targetCashbox.id,
        accountName: targetCashbox.name,
        type: 'EXCHANGE',
        description: notes,
        inAmount: targetAmount,
        outAmount: 0,
        currency: targetCurrency,
      ),
    ];
    movements.insertAll(0, entry);
    await _commitDocument({
      'id': docNo,
      'number': docNo,
      'type': 'exchange',
      'userId': currentUser.id,
      'userName': currentUser.name,
      'warehouse': currentUser.allowedWarehouse,
      'cashbox': sourceCashbox.name,
      'createdAt': date,
      'amount': sourceAmount,
      'currency': sourceCurrency,
      'targetAmount': targetAmount,
      'targetCurrency': targetCurrency,
      'description': notes,
      'lines': const [],
      'cashEntries': [
        {
          'cashbox': sourceCashbox.name,
          'currency': sourceCurrency,
          'amount': -sourceAmount
        },
        {
          'cashbox': targetCashbox.name,
          'currency': targetCurrency,
          'amount': targetAmount
        },
      ],
      'stockEntries': const [],
    }, entry);
    await saveAll();
    return docNo;
  }

  Future<void> _commitDocument(
    Map<String, dynamic> document,
    List<LedgerMovement> documentMovements,
  ) async {
    final id = document['id'] as String;
    if (syncRegistry.containsKey(id) ||
        documents.any((item) => item['id'] == id)) {
      throw StateError('المستند مسجل مسبقًا.');
    }
    document['hash'] = documentHash(document);
    documents.insert(0, document);
    final operation = {'id': id, 'entity': 'document', 'data': document};
    pendingOperations.add(operation);
    syncRegistry[id] = {
      'synced': false,
      'at': document['createdAt'],
      'hash': document['hash'],
    };
    try {
      await saveAll();
    } catch (_) {
      documents.remove(document);
      pendingOperations.remove(operation);
      syncRegistry.remove(id);
      movements.removeWhere((item) => item.docNo == document['number']);
      rethrow;
    }
    syncNow();
  }

  void _assertAccess(String warehouse, AccountModel cashbox) {
    if (currentUser.isAdmin) return;
    if (warehouse != currentUser.allowedWarehouse ||
        cashbox.category != 'CASHBOX' ||
        cashbox.name != currentUser.allowedCashbox) {
      throw StateError('هذا المخزن أو الصندوق خارج صلاحيات المستخدم.');
    }
  }

  void _assertWarehouseAccess(String warehouse) {
    if (!currentUser.isAdmin && warehouse != currentUser.allowedWarehouse) {
      throw StateError('هذا المخزن خارج صلاحيات المستخدم.');
    }
  }

  Future<void> sendManagerAlert({
    required String channel,
    required String operation,
    required String documentNumber,
    required double amount,
    required String currency,
    required AccountModel cashbox,
  }) async {
    final digits = managerPhone.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) throw StateError('أدخل رقم المدير من الإعدادات.');
    final balance = cashbox.balance;
    final text = [
      'إشعار محاسبي · $companyName',
      'المستخدم: ${currentUser.name}',
      'العملية: $operation',
      'المستند: $documentNumber',
      'المبلغ: ${amount.toStringAsFixed(2)} $currency',
      'الصندوق: ${cashbox.name}',
      'الرصيد: ${balance.toStringAsFixed(2)} $currency',
    ].join('\n');
    final uri = channel == 'sms'
        ? Uri(
            scheme: 'sms', path: managerPhone, queryParameters: {'body': text})
        : Uri.https('wa.me', '/$digits', {'text': text});
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      throw StateError('تعذر فتح تطبيق المراسلة.');
    }
  }

  Future<void> syncNow() async {
    if (syncing || cloudApiUrl.trim().isEmpty) return;
    syncing = true;
    syncError = null;
    notifyListeners();
    try {
      final uri = Uri.parse(cloudApiUrl.trim());
      if (uri.scheme != 'https' && !_isLoopback(uri.host)) {
        throw const FormatException('مزامنة السحابة تتطلب HTTPS.');
      }
      final headers = <String, String>{'content-type': 'application/json'};
      if (cloudApiToken.trim().isNotEmpty) {
        headers['authorization'] = 'Bearer ${cloudApiToken.trim()}';
      }
      final response = await http
          .post(
            uri,
            headers: headers,
            body: jsonEncode({
              'cursor': cursor,
              'operations': pendingOperations,
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('خادم المزامنة أعاد HTTP ${response.statusCode}.');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> || decoded['acceptedIds'] is! List) {
        throw const FormatException('استجابة Delta API غير صالحة.');
      }
      final accepted =
          (decoded['acceptedIds'] as List).whereType<String>().toSet();
      pendingOperations
          .removeWhere((operation) => accepted.contains(operation['id']));
      for (final id in accepted) {
        final registry = syncRegistry[id];
        if (registry != null) registry['synced'] = true;
        final document =
            documents.where((item) => item['id'] == id).firstOrNull;
        if (document != null) {
          for (final movement in movements.where(
            (item) => item.docNo == document['number'],
          )) {
            movement.isSynced = true;
          }
        }
      }
      final changes = decoded['changes'];
      if (changes is List) {
        for (final change in changes.whereType<Map<String, dynamic>>()) {
          final entity = change['entity'];
          final data = change['data'];
          if (entity == 'document' && data is Map<String, dynamic>) {
            if (!verifyDocument(data)) {
              throw const FormatException(
                  'رفض مستند سحابي لا يجتاز فحص البصمة.');
            }
            if (!documents.any((item) => item['id'] == data['id'])) {
              documents.add(Map<String, dynamic>.from(data));
            }
          } else if (entity == 'product' && data is Map<String, dynamic>) {
            final product = ProductModel.fromJson(data);
            final index = products.indexWhere((item) => item.id == product.id);
            if (index < 0) {
              products.add(product);
            } else {
              products[index] = product;
            }
          } else if (entity == 'rates' && data is Map) {
            exchangeRates = _asDoubleMap(data);
          }
        }
      }
      cursor = decoded['cursor'] as String? ?? cursor;
      online = true;
      await saveAll();
    } catch (error) {
      online = false;
      syncError = error.toString();
    } finally {
      syncing = false;
      notifyListeners();
    }
  }

  static String documentHash(Map<String, dynamic> document) {
    final content = Map<String, dynamic>.from(document)..remove('hash');
    return sha256
        .convert(utf8.encode(jsonEncode(_canonicalize(content))))
        .toString();
  }

  static bool verifyDocument(Map<String, dynamic> document) =>
      document['hash'] is String && document['hash'] == documentHash(document);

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

  static Map<String, double> _asDoubleMap(Map value) => {
        for (final entry in value.entries)
          entry.key.toString(): _number(entry.value),
      };

  static double _number(dynamic value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  static bool _isLoopback(String host) =>
      host == 'localhost' || host == '127.0.0.1' || host == '::1';
}
