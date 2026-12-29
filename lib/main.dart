import 'dart:async';

import 'package:flutter/material.dart';

import 'models/accounting_models.dart';
import 'screens/invoices_and_vouchers.dart';
import 'services/erp_engine.dart';

const _blue = Color(0xFF0D63A5);
const _background = Color(0xFFF4F7FB);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await ErpEngine.instance.init();
    runApp(const MohasebApp());
  } catch (error) {
    runApp(_StartupErrorApp(error: error));
  }
}

class MohasebApp extends StatelessWidget {
  const MohasebApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'محاسب برو',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: _blue),
          scaffoldBackgroundColor: _background,
          appBarTheme: const AppBarTheme(
            backgroundColor: _blue,
            foregroundColor: Colors.white,
            elevation: 0,
          ),
          useMaterial3: true,
        ),
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        ),
        home: const MainDashboard(),
      );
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

class MainDashboard extends StatefulWidget {
  const MainDashboard({super.key});

  @override
  State<MainDashboard> createState() => _MainDashboardState();
}

class _MainDashboardState extends State<MainDashboard> {
  final _engine = ErpEngine.instance;
  late String _warehouse = _engine.currentUser.allowedWarehouse;

  @override
  void initState() {
    super.initState();
    _engine.addListener(_refresh);
    unawaited(_engine.syncNow());
  }

  @override
  void dispose() {
    _engine.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }

  Future<void> _selectUser(AppUser user) async {
    try {
      await _engine.selectUser(user);
      setState(() => _warehouse = user.allowedWarehouse);
    } catch (error) {
      _message('تعذر تبديل المستخدم: $error');
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final user = _engine.currentUser;
    final visibleDocuments = user.isAdmin
        ? _engine.documents
        : _engine.documents.where((doc) => doc['userId'] == user.id).toList();
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _engine.companyName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(
              '${user.name} · ${user.prefix}',
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'مزامنة السحابة',
            onPressed: () async {
              await _engine.syncNow();
              if (mounted && _engine.syncError != null) {
                _message('تعذرت المزامنة: ${_engine.syncError}');
              }
            },
            icon: _engine.syncing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Badge(
                    label: Text('${_engine.unsyncedCount}'),
                    child: Icon(
                      _engine.online ? Icons.cloud_done : Icons.cloud_off,
                    ),
                  ),
          ),
          IconButton(
            tooltip: 'الإعدادات',
            onPressed: () => _open(const SettingsScreen()),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _DashboardSummary(
            user: user,
            engine: _engine,
            documentCount: visibleDocuments.length,
          ),
          const SizedBox(height: 12),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 1.65,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            children: [
              _QuickAction(
                title: 'المبيعات',
                icon: Icons.point_of_sale,
                onTap: () => _open(const InvoiceScreen(isSale: true)),
              ),
              _QuickAction(
                title: 'قبض / صرف',
                icon: Icons.payments_outlined,
                onTap: () => _open(const VoucherScreen()),
              ),
              _QuickAction(
                title: 'المشتريات',
                icon: Icons.shopping_bag_outlined,
                onTap: () => _open(const InvoiceScreen(isSale: false)),
              ),
              _QuickAction(
                title: 'الحسابات',
                icon: Icons.account_tree_outlined,
                onTap: () => _open(const AccountsTreeScreen()),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const _SectionHeading(title: 'إدارة النظام'),
          _DashboardMenuTile(
            icon: Icons.receipt_long,
            title: 'الفواتير والمستندات',
            subtitle: '${visibleDocuments.length} مستند',
            onTap: () => _open(const DocumentListScreen()),
          ),
          _DashboardMenuTile(
            icon: Icons.trending_up,
            title: 'قائمة الدخل والأرباح والخسائر',
            subtitle: user.isAdmin ? 'متاح للمدير العام' : 'خاص بالمدير العام',
            enabled: user.isAdmin,
            onTap: () => _open(const IncomeStatementScreen()),
          ),
          _DashboardMenuTile(
            icon: Icons.inventory_2_outlined,
            title: 'حركة الأصناف والمخازن',
            subtitle: _warehouse,
            onTap: () => _open(StockMovementScreen(warehouse: _warehouse)),
          ),
          _DashboardMenuTile(
            icon: Icons.account_balance_wallet_outlined,
            title: 'حركة الصناديق والمحافظ',
            subtitle: 'كشف حركة متعدد العملات',
            onTap: () => _open(const CashboxMovementScreen()),
          ),
          _DashboardMenuTile(
            icon: Icons.currency_exchange,
            title: 'العملات والمصارفة',
            subtitle: 'أسعار الصرف والتحويل',
            onTap: () => _open(const CurrencyExchangeScreen()),
          ),
          _DashboardMenuTile(
            icon: Icons.people_alt_outlined,
            title: 'العملاء والموردون',
            subtitle: 'دليل الحسابات والأرصدة',
            onTap: () => _open(const AccountsTreeScreen()),
          ),
          if (user.isAdmin)
            _DashboardMenuTile(
              icon: Icons.admin_panel_settings_outlined,
              title: 'تبديل المستخدم',
              subtitle: 'المدير والموزعان',
              onTap: () => _showUserPicker(context),
            ),
          const SizedBox(height: 12),
          Text(
            'المزامنة: ${_engine.unsyncedCount} عملية معلقة · '
            '${_engine.online ? 'متصل' : 'محلي'}',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.black54),
          ),
        ],
      ),
      bottomNavigationBar: user.isAdmin
          ? _WarehouseSwitcher(
              warehouse: _warehouse,
              warehouses: _engine.warehouses,
              onChanged: (value) => setState(() => _warehouse = value),
            )
          : SafeArea(
              top: false,
              child: Container(
                color: _blue,
                padding: const EdgeInsets.all(12),
                child: Text(
                  '${user.allowedWarehouse} · ${user.allowedCashbox}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
    );
  }

  Future<void> _showUserPicker(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final user in _engine.users)
              ListTile(
                leading: CircleAvatar(child: Text(user.prefix)),
                title: Text(user.name),
                subtitle: Text(
                  '${user.allowedWarehouse} · ${user.allowedCashbox}',
                ),
                onTap: () async {
                  Navigator.pop(context);
                  await _selectUser(user);
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _DashboardSummary extends StatelessWidget {
  const _DashboardSummary({
    required this.user,
    required this.engine,
    required this.documentCount,
  });

  final AppUser user;
  final ErpEngine engine;
  final int documentCount;

  @override
  Widget build(BuildContext context) {
    final balance = engine.accounts
        .where(
          (account) =>
              account.category == 'CASHBOX' &&
              (user.isAdmin
                  ? account.name == user.allowedCashbox
                  : account.name == user.allowedCashbox),
        )
        .fold<double>(0, (sum, account) => sum + account.balance);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [_blue, Color(0xFF174B79)],
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'مرحبًا، ${user.name}',
            style: const TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 6),
          Text(
            '${balance.toStringAsFixed(0)} ريال',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 26,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _SummaryPill(
                title: 'المستندات',
                value: '$documentCount',
              ),
              const SizedBox(width: 8),
              _SummaryPill(
                title: 'معلّق',
                value: '${engine.unsyncedCount}',
              ),
              if (user.isAdmin) ...[
                const SizedBox(width: 8),
                _SummaryPill(
                  title: 'صافي الربح',
                  value: engine.netProfit.toStringAsFixed(0),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _SummaryPill extends StatelessWidget {
  const _SummaryPill({required this.title, required this.value});

  final String title;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.13),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(color: Colors.white70)),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      );
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.title,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: _blue.withOpacity(0.1),
                  foregroundColor: _blue,
                  child: Icon(icon),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 4, 2, 8),
        child: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
        ),
      );
}

class _DashboardMenuTile extends StatelessWidget {
  const _DashboardMenuTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 6),
        child: ListTile(
          enabled: enabled,
          leading: Icon(icon, color: enabled ? _blue : Colors.grey),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_left),
          onTap: enabled
              ? onTap
              : () => ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('هذه الشاشة متاحة للمدير العام فقط.'),
                    ),
                  ),
        ),
      );
}

class _WarehouseSwitcher extends StatelessWidget {
  const _WarehouseSwitcher({
    required this.warehouse,
    required this.warehouses,
    required this.onChanged,
  });

  final String warehouse;
  final List<String> warehouses;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Container(
          color: _blue,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: Row(
            children: [
              const Icon(Icons.warehouse_outlined, color: Colors.white),
              const SizedBox(width: 8),
              const Text('المخزن', style: TextStyle(color: Colors.white)),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButton<String>(
                  value: warehouses.contains(warehouse)
                      ? warehouse
                      : warehouses.first,
                  isExpanded: true,
                  dropdownColor: Colors.white,
                  underline: const SizedBox.shrink(),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                  iconEnabledColor: Colors.white,
                  items: warehouses
                      .map(
                        (item) => DropdownMenuItem(
                          value: item,
                          child: Text(item),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) onChanged(value);
                  },
                ),
              ),
            ],
          ),
        ),
      );
}

class IncomeStatementScreen extends StatelessWidget {
  const IncomeStatementScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final engine = ErpEngine.instance;
    if (!engine.currentUser.isAdmin) {
      return const _RestrictedScreen(title: 'قائمة الدخل');
    }
    return Scaffold(
      appBar: AppBar(title: const Text('قائمة الدخل')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _FinancialLine(
            title: 'إيرادات المبيعات',
            amount: engine.totalSalesRevenue,
            icon: Icons.trending_up,
          ),
          _FinancialLine(
            title: 'تكلفة البضاعة المباعة',
            amount: -engine.totalCostOfGoodsSold,
            icon: Icons.inventory_2_outlined,
          ),
          _FinancialLine(
            title: 'مجمل الربح',
            amount: engine.grossProfit,
            emphasize: true,
            icon: Icons.calculate_outlined,
          ),
          _FinancialLine(
            title: 'المصروفات التشغيلية',
            amount: -engine.totalOperatingExpenses,
            icon: Icons.money_off,
          ),
          _FinancialLine(
            title: 'صافي الربح',
            amount: engine.netProfit,
            emphasize: true,
            icon: Icons.account_balance,
          ),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'تُحتسب القيم الأساسية من المستندات المرحلة فقط، وتحويل العملة يعتمد على أسعار الصرف المحفوظة.',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FinancialLine extends StatelessWidget {
  const _FinancialLine({
    required this.title,
    required this.amount,
    required this.icon,
    this.emphasize = false,
  });

  final String title;
  final double amount;
  final IconData icon;
  final bool emphasize;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          leading: Icon(icon, color: emphasize ? _blue : Colors.black54),
          title: Text(
            title,
            style: TextStyle(
              fontWeight: emphasize ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          trailing: Text(
            '${amount.toStringAsFixed(2)} ريال قديم',
            style: TextStyle(
              color: amount < 0 ? Colors.red.shade700 : _blue,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      );
}

class StockMovementScreen extends StatefulWidget {
  const StockMovementScreen({super.key, required this.warehouse});

  final String warehouse;

  @override
  State<StockMovementScreen> createState() => _StockMovementScreenState();
}

class _StockMovementScreenState extends State<StockMovementScreen> {
  final _engine = ErpEngine.instance;
  late String _warehouse = widget.warehouse;

  @override
  Widget build(BuildContext context) {
    final products = _engine.products;
    return Scaffold(
      appBar: AppBar(title: const Text('حركة الأصناف')),
      body: Column(
        children: [
          if (_engine.currentUser.isAdmin)
            Padding(
              padding: const EdgeInsets.all(10),
              child: DropdownButtonFormField<String>(
                value: _warehouse,
                decoration: const InputDecoration(labelText: 'المخزن'),
                items: _engine.warehouses
                    .map(
                      (warehouse) => DropdownMenuItem(
                        value: warehouse,
                        child: Text(warehouse),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) setState(() => _warehouse = value);
                },
              ),
            ),
          Expanded(
            child: products.isEmpty
                ? const Center(
                    child: Text('لا توجد أصناف. أضف صنفًا من زر الإضافة.'),
                  )
                : ListView(
                    padding: const EdgeInsets.all(10),
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: const [
                              Expanded(
                                flex: 3,
                                child: Text(
                                  'الصنف',
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  'وارد',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  'منصرف',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  'متاح',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      for (final product in products)
                        Card(
                          margin: const EdgeInsets.only(bottom: 6),
                          child: ListTile(
                            title: Text(product.name),
                            subtitle: Text(
                              'بيع ${product.salePrice.toStringAsFixed(0)} · '
                              'تكلفة ${product.costPrice.toStringAsFixed(0)}',
                            ),
                            trailing: SizedBox(
                              width: 205,
                              child: Row(
                                children: [
                                  _StockCell(
                                    value: product.warehouseIn[_warehouse] ?? 0,
                                  ),
                                  _StockCell(
                                    value:
                                        product.warehouseOut[_warehouse] ?? 0,
                                  ),
                                  _StockCell(
                                    value:
                                        product.warehouseQty[_warehouse] ?? 0,
                                    bold: true,
                                  ),
                                ],
                              ),
                            ),
                            onTap: () => _showMovement(context, product),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
      floatingActionButton: _engine.currentUser.isAdmin
          ? FloatingActionButton.extended(
              onPressed: () => _showAddProduct(context),
              icon: const Icon(Icons.add),
              label: const Text('صنف / حركة'),
            )
          : null,
    );
  }

  Future<void> _showAddProduct(BuildContext context) async {
    final name = TextEditingController();
    final cost = TextEditingController(text: '0');
    final price = TextEditingController(text: '0');
    final qty = TextEditingController(text: '0');
    var incoming = true;
    var createProduct = true;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('إضافة صنف أو حركة مخزون'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  title: const Text('صنف جديد'),
                  value: createProduct,
                  onChanged: (value) =>
                      setDialogState(() => createProduct = value),
                ),
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'اسم الصنف'),
                ),
                if (createProduct) ...[
                  _editNumber(cost, 'سعر التكلفة'),
                  _editNumber(price, 'سعر البيع'),
                ],
                _editNumber(qty, createProduct ? 'رصيد افتتاحي' : 'الكمية'),
                if (!createProduct)
                  SwitchListTile(
                    title: Text(incoming ? 'وارد' : 'منصرف'),
                    value: incoming,
                    onChanged: (value) =>
                        setDialogState(() => incoming = value),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () async {
                final quantity = double.tryParse(qty.text) ?? 0;
                try {
                  if (createProduct) {
                    if (name.text.trim().isEmpty) {
                      throw ArgumentError('أدخل اسم الصنف.');
                    }
                    final product = ProductModel(
                      id: 'product-${DateTime.now().microsecondsSinceEpoch}',
                      name: name.text.trim(),
                      costPrice: double.tryParse(cost.text) ?? 0,
                      salePrice: double.tryParse(price.text) ?? 0,
                      warehouseQty: {_warehouse: quantity},
                      warehouseIn: {_warehouse: quantity},
                      warehouseOut: {},
                    );
                    await _engine.saveProduct(product);
                  } else {
                    final product = _engine.products
                        .where((item) => item.name == name.text.trim())
                        .firstOrNull;
                    if (product == null) {
                      throw StateError('الصنف غير موجود.');
                    }
                    await _engine.postStockMovement(
                      product: product,
                      warehouse: _warehouse,
                      quantity: quantity,
                      incoming: incoming,
                    );
                  }
                  if (context.mounted) Navigator.pop(context);
                } catch (error) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('تعذر الحفظ: $error')),
                    );
                  }
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    name.dispose();
    cost.dispose();
    price.dispose();
    qty.dispose();
  }

  void _showMovement(BuildContext context, ProductModel product) {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                product.name,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text('المخزن: $_warehouse'),
              Text('الوارد: ${product.warehouseIn[_warehouse] ?? 0}'),
              Text('المنصرف: ${product.warehouseOut[_warehouse] ?? 0}'),
              Text('المتاح: ${product.warehouseQty[_warehouse] ?? 0}'),
            ],
          ),
        ),
      ),
    );
  }
}

class _StockCell extends StatelessWidget {
  const _StockCell({required this.value, this.bold = false});

  final double value;
  final bool bold;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Text(
          value.toStringAsFixed(0),
          textAlign: TextAlign.center,
          style: TextStyle(fontWeight: bold ? FontWeight.bold : null),
        ),
      );
}

class AccountsTreeScreen extends StatefulWidget {
  const AccountsTreeScreen({super.key});

  @override
  State<AccountsTreeScreen> createState() => _AccountsTreeScreenState();
}

class _AccountsTreeScreenState extends State<AccountsTreeScreen> {
  final _engine = ErpEngine.instance;
  String _category = 'ALL';

  @override
  Widget build(BuildContext context) {
    final user = _engine.currentUser;
    final categories = <String, String>{
      'ALL': 'الكل',
      'CUSTOMERS': 'العملاء',
      'SUPPLIERS': 'الموردون',
      'CASHBOX': 'الصناديق',
      'EXPENSES': 'المصروفات',
      'REVENUES': 'الإيرادات',
    };
    final accounts = _engine.accounts.where((account) {
      if (_category != 'ALL' && account.category != _category) return false;
      if (account.category == 'CASHBOX' && !user.isAdmin) {
        return account.name == user.allowedCashbox;
      }
      if (account.category == 'CUSTOMERS' && !user.isAdmin) {
        return _engine.customers.any(
          (customer) =>
              customer['id'] == account.id && customer['ownerId'] == user.id,
        );
      }
      return true;
    }).toList();
    final dueToUs = accounts
        .where(
            (account) => account.category == 'CUSTOMERS' && account.balance > 0)
        .fold<double>(0, (sum, account) => sum + account.balance);
    final dueByUs = accounts
        .where((account) =>
            (account.category == 'CUSTOMERS' ||
                account.category == 'SUPPLIERS') &&
            account.balance < 0)
        .fold<double>(0, (sum, account) => sum - account.balance);
    return Scaffold(
      appBar: AppBar(title: const Text('شجرة الحسابات')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _addAccount(context),
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          if (user.isAdmin)
            Card(
              margin: const EdgeInsets.all(10),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'لك\n${dueToUs.toStringAsFixed(0)}',
                        style: const TextStyle(
                          color: _blue,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        'عليك\n${dueByUs.toStringAsFixed(0)}',
                        style: const TextStyle(
                          color: Colors.red,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                for (final entry in categories.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: ChoiceChip(
                      label: Text(entry.value),
                      selected: _category == entry.key,
                      onSelected: (_) => setState(() => _category = entry.key),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: accounts.isEmpty
                ? const Center(child: Text('لا توجد حسابات في هذا التصنيف.'))
                : ListView.builder(
                    padding: const EdgeInsets.all(10),
                    itemCount: accounts.length,
                    itemBuilder: (context, index) {
                      final account = accounts[index];
                      return Card(
                        margin: const EdgeInsets.only(bottom: 6),
                        child: ListTile(
                          leading: Icon(_accountIcon(account.category)),
                          title: Text(account.name),
                          subtitle: Text(
                            '${categories[account.category] ?? account.category} · ${account.currency}',
                          ),
                          trailing: Text(
                            '${account.balance.toStringAsFixed(2)}',
                            style: TextStyle(
                              color: account.balance < 0
                                  ? Colors.red
                                  : Colors.green.shade700,
                              fontWeight: FontWeight.bold,
                            ),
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

  Future<void> _addAccount(BuildContext context) async {
    final name = TextEditingController();
    var category = 'CUSTOMERS';
    var currency = 'YER_OLD';
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('إضافة حساب'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'اسم الحساب'),
              ),
              DropdownButtonFormField<String>(
                value: category,
                decoration: const InputDecoration(labelText: 'التصنيف'),
                items: const [
                  DropdownMenuItem(
                    value: 'CUSTOMERS',
                    child: Text('عميل'),
                  ),
                  DropdownMenuItem(
                    value: 'SUPPLIERS',
                    child: Text('مورد'),
                  ),
                  DropdownMenuItem(
                    value: 'CASHBOX',
                    child: Text('صندوق'),
                  ),
                  DropdownMenuItem(
                    value: 'EXPENSES',
                    child: Text('مصروفات'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(() => category = value);
                  }
                },
              ),
              DropdownButtonFormField<String>(
                value: currency,
                decoration: const InputDecoration(labelText: 'العملة'),
                items: ErpEngine.currencyNames.keys
                    .map(
                      (item) => DropdownMenuItem(
                        value: item,
                        child: Text(item),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(() => currency = value);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  await _engine.addAccount(
                    name: name.text,
                    category: category,
                    currency: currency,
                  );
                  if (context.mounted) Navigator.pop(context);
                } catch (error) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('تعذر حفظ الحساب: $error')),
                    );
                  }
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    name.dispose();
  }
}

class CashboxMovementScreen extends StatefulWidget {
  const CashboxMovementScreen({super.key});

  @override
  State<CashboxMovementScreen> createState() => _CashboxMovementScreenState();
}

class _CashboxMovementScreenState extends State<CashboxMovementScreen> {
  final _engine = ErpEngine.instance;
  String _currency = 'YER_OLD';

  @override
  Widget build(BuildContext context) {
    final boxes = _engine.accounts.where(
      (account) =>
          account.category == 'CASHBOX' &&
          account.currency == _currency &&
          (_engine.currentUser.isAdmin ||
              account.name == _engine.currentUser.allowedCashbox),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('حركة الصناديق والمحافظ')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: DropdownButtonFormField<String>(
              value: _currency,
              decoration: const InputDecoration(labelText: 'العملة'),
              items: ErpEngine.currencyNames.keys
                  .map(
                    (item) => DropdownMenuItem(value: item, child: Text(item)),
                  )
                  .toList(),
              onChanged: (value) =>
                  setState(() => _currency = value ?? _currency),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(10),
              children: [
                for (final account in boxes)
                  Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      leading: const Icon(
                        Icons.account_balance_wallet_outlined,
                        color: _blue,
                      ),
                      title: Text(account.name),
                      subtitle: Text(
                        '${account.balance.toStringAsFixed(2)} $_currency',
                      ),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => _openStatement(context, account),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _openStatement(BuildContext context, AccountModel account) {
    final rows = _engine.movements
        .where((movement) =>
            movement.accountId == account.id && movement.currency == _currency)
        .toList();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.75,
          child: Column(
            children: [
              ListTile(
                title: Text(
                  account.name,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  'الرصيد: ${account.balance.toStringAsFixed(2)} $_currency',
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: rows.isEmpty
                    ? const Center(child: Text('لا توجد حركات مسجلة.'))
                    : ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (context, index) {
                          final row = rows[index];
                          return ListTile(
                            title: Text(row.description),
                            subtitle: Text(
                              '${row.docNo} · ${row.date.substring(0, 10)}',
                            ),
                            trailing: Text(
                              row.inAmount > 0
                                  ? '+${row.inAmount.toStringAsFixed(2)}'
                                  : '-${row.outAmount.toStringAsFixed(2)}',
                              style: TextStyle(
                                color: row.inAmount > 0
                                    ? Colors.green
                                    : Colors.red,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CurrencyExchangeScreen extends StatefulWidget {
  const CurrencyExchangeScreen({super.key});

  @override
  State<CurrencyExchangeScreen> createState() => _CurrencyExchangeScreenState();
}

class _CurrencyExchangeScreenState extends State<CurrencyExchangeScreen> {
  final _engine = ErpEngine.instance;
  final _sourceAmount = TextEditingController();
  final _targetAmount = TextEditingController();
  String _sourceCurrency = 'YER_OLD';
  String _targetCurrency = 'SAR';
  late AccountModel _source;
  late AccountModel _target;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _source = _engine.cashboxByName(
      _engine.currentUser.allowedCashbox,
      _sourceCurrency,
    );
    _target = _engine.cashboxByName(
      _engine.currentUser.allowedCashbox,
      _targetCurrency,
    );
  }

  @override
  void dispose() {
    _sourceAmount.dispose();
    _targetAmount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currencies = ErpEngine.currencyNames.keys.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('أسعار الصرف والمصارفة')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (_engine.currentUser.isAdmin)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'أسعار الصرف مقابل الريال اليمني القديم',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    for (final currency in currencies)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          '${ErpEngine.currencyNames[currency]}: '
                          '${_engine.exchangeRates[currency]?.toStringAsFixed(2) ?? '1.00'}',
                        ),
                      ),
                    OutlinedButton(
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => const SettingsScreen(),
                        ),
                      ),
                      child: const Text('تعديل أسعار الصرف'),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  DropdownButtonFormField<String>(
                    value: _sourceCurrency,
                    decoration: const InputDecoration(labelText: 'من العملة'),
                    items: currencies
                        .map((item) => DropdownMenuItem(
                              value: item,
                              child: Text(item),
                            ))
                        .toList(),
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        _sourceCurrency = value;
                        _source = _engine.cashboxByName(
                          _engine.currentUser.allowedCashbox,
                          value,
                        );
                      });
                    },
                  ),
                  _numberInput(_sourceAmount, 'المبلغ المصدر'),
                  DropdownButtonFormField<String>(
                    value: _targetCurrency,
                    decoration: const InputDecoration(labelText: 'إلى العملة'),
                    items: currencies
                        .map((item) => DropdownMenuItem(
                              value: item,
                              child: Text(item),
                            ))
                        .toList(),
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        _targetCurrency = value;
                        _target = _engine.cashboxByName(
                          _engine.currentUser.allowedCashbox,
                          value,
                        );
                      });
                    },
                  ),
                  _numberInput(_targetAmount, 'المبلغ المستلم'),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _saving ? null : _exchange,
                    icon: const Icon(Icons.currency_exchange),
                    label: Text(_saving ? 'جارٍ الحفظ...' : 'تنفيذ المصارفة'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _exchange() async {
    final sourceAmount = double.tryParse(_sourceAmount.text) ?? 0;
    final targetAmount = double.tryParse(_targetAmount.text) ?? 0;
    setState(() => _saving = true);
    try {
      final number = await _engine.postCurrencyExchange(
        sourceCashbox: _source,
        sourceCurrency: _sourceCurrency,
        sourceAmount: sourceAmount,
        targetCashbox: _target,
        targetCurrency: _targetCurrency,
        targetAmount: targetAmount,
        notes: 'مصارفة عملات',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم حفظ المصارفة $number')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذرت المصارفة: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _engine = ErpEngine.instance;
  late final _company = TextEditingController(text: _engine.companyName);
  late final _phone = TextEditingController(text: _engine.managerPhone);
  late final _url = TextEditingController(text: _engine.cloudApiUrl);
  late final _token = TextEditingController(text: _engine.cloudApiToken);
  late final Map<String, TextEditingController> _rates = {
    for (final currency in ErpEngine.currencyNames.keys)
      currency: TextEditingController(
        text: (_engine.exchangeRates[currency] ?? 1).toString(),
      ),
  };
  bool _autoNotify = ErpEngine.instance.autoNotifyManager;
  bool _saving = false;

  @override
  void dispose() {
    _company.dispose();
    _phone.dispose();
    _url.dispose();
    _token.dispose();
    for (final controller in _rates.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final rates = <String, double>{};
    for (final entry in _rates.entries) {
      final value = double.tryParse(entry.value.text);
      if (value == null || value <= 0) {
        _message('أدخل سعر صرف موجبًا للعملة ${entry.key}.');
        return;
      }
      rates[entry.key] = value;
    }
    setState(() => _saving = true);
    try {
      await _engine.updateSettings(
        company: _company.text,
        phone: _phone.text,
        apiUrl: _url.text,
        apiToken: _token.text,
        autoNotify: _autoNotify,
        rates: rates,
      );
      if (mounted) _message('تم حفظ الإعدادات.');
    } catch (error) {
      if (mounted) _message('تعذر حفظ الإعدادات: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('إعدادات النظام')),
        body: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    const _SectionHeading(title: 'المؤسسة والمدير'),
                    TextField(
                      controller: _company,
                      decoration:
                          const InputDecoration(labelText: 'اسم المؤسسة'),
                    ),
                    TextField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'جوال / WhatsApp المدير',
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('اقتراح إشعار المدير بعد الترحيل'),
                      value: _autoNotify,
                      onChanged: (value) => setState(() => _autoNotify = value),
                    ),
                  ],
                ),
              ),
            ),
            if (_engine.currentUser.isAdmin) ...[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      const _SectionHeading(title: 'المستخدم النشط'),
                      DropdownButtonFormField<String>(
                        value: _engine.currentUser.id,
                        items: _engine.users
                            .map(
                              (user) => DropdownMenuItem(
                                value: user.id,
                                child: Text(
                                  '${user.name} (${user.prefix}) · ${user.allowedWarehouse}',
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (id) async {
                          if (id == null) return;
                          final user =
                              _engine.users.firstWhere((item) => item.id == id);
                          await _engine.selectUser(user);
                          if (mounted) setState(() {});
                        },
                        decoration:
                            const InputDecoration(labelText: 'تبديل المستخدم'),
                      ),
                    ],
                  ),
                ),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      const _SectionHeading(title: 'العملات وأسعار الصرف'),
                      for (final entry in ErpEngine.currencyNames.entries)
                        _numberInput(
                          _rates[entry.key]!,
                          '${entry.value} (${entry.key})',
                        ),
                    ],
                  ),
                ),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      const _SectionHeading(title: 'المزامنة السحابية'),
                      TextField(
                        controller: _url,
                        keyboardType: TextInputType.url,
                        decoration:
                            const InputDecoration(labelText: 'رابط Delta API'),
                      ),
                      TextField(
                        controller: _token,
                        obscureText: true,
                        decoration: const InputDecoration(labelText: 'رمز API'),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () async {
                          await _engine.syncNow();
                          if (mounted) {
                            _message(
                              _engine.syncError ??
                                  'حالة الاتصال: ${_engine.online ? 'متصل' : 'غير متصل'}',
                            );
                          }
                        },
                        icon: const Icon(Icons.sync),
                        label: const Text('مزامنة الآن'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ الإعدادات'),
            ),
          ],
        ),
      );
}

class DocumentListScreen extends StatelessWidget {
  const DocumentListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final engine = ErpEngine.instance;
    final docs = engine.documents.where((document) {
      return engine.currentUser.isAdmin ||
          document['userId'] == engine.currentUser.id;
    }).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('الفواتير والمستندات')),
      body: docs.isEmpty
          ? const Center(child: Text('لا توجد مستندات محفوظة.'))
          : ListView.builder(
              padding: const EdgeInsets.all(10),
              itemCount: docs.length,
              itemBuilder: (context, index) {
                final document = docs[index];
                final type = document['type'] as String? ?? '';
                return Card(
                  margin: const EdgeInsets.only(bottom: 6),
                  child: ListTile(
                    leading: const Icon(Icons.receipt_long, color: _blue),
                    title: Text(
                      '${document['number']} · ${_docTypeName(type)}',
                    ),
                    subtitle: Text(
                      '${document['userName']} · ${document['warehouse']} · '
                      '${document['createdAt']}',
                    ),
                    trailing: Text(
                      '${_number(document['amount']).toStringAsFixed(2)} ${document['currency']}',
                    ),
                    onTap: () => showDialog<void>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: Text('المستند ${document['number']}'),
                        content: Text(
                          'النوع: ${_docTypeName(type)}\n'
                          'الطرف: ${document['customerName'] ?? ''}\n'
                          'المبلغ: ${_number(document['amount']).toStringAsFixed(2)} ${document['currency']}\n'
                          'البصمة: ${document['hash'] ?? 'غير متوفرة'}',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('إغلاق'),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _RestrictedScreen extends StatelessWidget {
  const _RestrictedScreen({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: const Center(
          child: Text('هذه البيانات متاحة للمدير العام فقط.'),
        ),
      );
}

Widget _numberInput(TextEditingController controller, String label) =>
    TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label),
    );

Widget _editNumber(TextEditingController controller, String label) =>
    _numberInput(controller, label);

IconData _accountIcon(String category) => switch (category) {
      'CUSTOMERS' => Icons.people_alt_outlined,
      'SUPPLIERS' => Icons.factory_outlined,
      'CASHBOX' => Icons.account_balance_wallet_outlined,
      'EXPENSES' => Icons.money_off_csred_outlined,
      _ => Icons.folder_outlined,
    };

String _docTypeName(String type) => switch (type) {
      'sale' => 'فاتورة مبيعات',
      'sale_return' => 'مرتجع مبيعات',
      'purchase' => 'فاتورة مشتريات',
      'purchase_return' => 'مرتجع مشتريات',
      'receipt' => 'سند قبض',
      'payment' => 'سند صرف',
      'exchange' => 'مصارفة',
      'stock_in' => 'وارد مخزني',
      'stock_out' => 'منصرف مخزني',
      'account' => 'حركة حساب',
      _ => type,
    };

double _number(dynamic value) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
