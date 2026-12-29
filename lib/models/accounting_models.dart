class AppUser {
  const AppUser({
    required this.id,
    required this.name,
    required this.prefix,
    required this.role,
    required this.allowedWarehouse,
    required this.allowedCashbox,
  });

  final String id;
  final String name;
  final String prefix;
  final String role;
  final String allowedWarehouse;
  final String allowedCashbox;

  bool get isAdmin => role == 'ADMIN';
  bool get isDistributor => role == 'DISTRIBUTOR';
  String get salesPrefix => '${prefix}1';
  String get receiptPrefix => 'RC-${prefix}1';
  String get paymentPrefix => 'PY-${prefix}1';
  String get exchangePrefix => 'EX-${prefix}1';

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'prefix': prefix,
        'role': role,
        'allowedWarehouse': allowedWarehouse,
        'allowedCashbox': allowedCashbox,
      };

  factory AppUser.fromJson(Map<String, dynamic> json) => AppUser(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        prefix: json['prefix'] as String? ?? '',
        role: json['role'] as String? ?? 'DISTRIBUTOR',
        allowedWarehouse: json['allowedWarehouse'] as String? ?? '',
        allowedCashbox: json['allowedCashbox'] as String? ?? '',
      );
}

class AccountModel {
  AccountModel({
    required this.id,
    required this.name,
    required this.category,
    this.currency = 'YER_OLD',
    this.balance = 0,
  });

  String id;
  String name;
  String category;
  String currency;
  double balance;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category,
        'currency': currency,
        'balance': balance,
      };

  factory AccountModel.fromJson(Map<String, dynamic> json) => AccountModel(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        category: json['category'] as String? ?? 'CUSTOMERS',
        currency: json['currency'] as String? ?? 'YER_OLD',
        balance: (json['balance'] as num?)?.toDouble() ?? 0,
      );
}

class ProductModel {
  ProductModel({
    required this.id,
    required this.name,
    required this.costPrice,
    required this.salePrice,
    required this.warehouseQty,
    required this.warehouseIn,
    required this.warehouseOut,
  });

  String id;
  String name;
  double costPrice;
  double salePrice;
  Map<String, double> warehouseQty;
  Map<String, double> warehouseIn;
  Map<String, double> warehouseOut;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'costPrice': costPrice,
        'salePrice': salePrice,
        'warehouseQty': warehouseQty,
        'warehouseIn': warehouseIn,
        'warehouseOut': warehouseOut,
      };

  factory ProductModel.fromJson(Map<String, dynamic> json) => ProductModel(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        costPrice: _number(json['costPrice'] ?? json['cost']),
        salePrice: _number(json['salePrice'] ?? json['price']),
        warehouseQty: _numberMap(json['warehouseQty']),
        warehouseIn: _numberMap(json['warehouseIn']),
        warehouseOut: _numberMap(json['warehouseOut']),
      );
}

class InvoiceLine {
  const InvoiceLine({
    required this.productId,
    required this.productName,
    required this.qty,
    this.freeQty = 0,
    required this.price,
    required this.costPrice,
  });

  final String productId;
  final String productName;
  final double qty;
  final double freeQty;
  final double price;
  final double costPrice;

  double get subtotal => qty * price;
  double get totalCost => (qty + freeQty) * costPrice;

  Map<String, dynamic> toJson() => {
        'productId': productId,
        'productName': productName,
        'name': productName,
        'qty': qty,
        'quantity': qty,
        'freeQty': freeQty,
        'freeQuantity': freeQty,
        'price': price,
        'costPrice': costPrice,
      };

  factory InvoiceLine.fromJson(Map<String, dynamic> json) => InvoiceLine(
        productId: json['productId'] as String? ?? '',
        productName:
            json['productName'] as String? ?? json['name'] as String? ?? '',
        qty: _number(json['qty'] ?? json['quantity']),
        freeQty: _number(json['freeQty'] ?? json['freeQuantity']),
        price: _number(json['price']),
        costPrice: _number(json['costPrice'] ?? json['cost']),
      );
}

class LedgerMovement {
  LedgerMovement({
    required this.id,
    required this.docNo,
    required this.date,
    required this.accountId,
    required this.accountName,
    required this.type,
    required this.description,
    required this.inAmount,
    required this.outAmount,
    required this.currency,
    this.isSynced = false,
  });

  String id;
  String docNo;
  String date;
  String accountId;
  String accountName;
  String type;
  String description;
  double inAmount;
  double outAmount;
  String currency;
  bool isSynced;

  Map<String, dynamic> toJson() => {
        'id': id,
        'docNo': docNo,
        'date': date,
        'accountId': accountId,
        'accountName': accountName,
        'type': type,
        'description': description,
        'inAmount': inAmount,
        'outAmount': outAmount,
        'currency': currency,
        'isSynced': isSynced,
      };

  factory LedgerMovement.fromJson(Map<String, dynamic> json) => LedgerMovement(
        id: json['id'] as String? ?? '',
        docNo: json['docNo'] as String? ?? '',
        date: json['date'] as String? ?? '',
        accountId: json['accountId'] as String? ?? '',
        accountName: json['accountName'] as String? ?? '',
        type: json['type'] as String? ?? '',
        description: json['description'] as String? ?? '',
        inAmount: _number(json['inAmount']),
        outAmount: _number(json['outAmount']),
        currency: json['currency'] as String? ?? 'YER_OLD',
        isSynced: json['isSynced'] as bool? ?? false,
      );
}

double _number(dynamic value) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

Map<String, double> _numberMap(dynamic value) {
  if (value is! Map) return <String, double>{};
  return {
    for (final entry in value.entries)
      entry.key.toString(): _number(entry.value),
  };
}
