import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image/image.dart' as img;
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _blue = Color(0xFF0D63A5);

void main() {
  runApp(const MohasebApp());
}

class MohasebApp extends StatelessWidget {
  const MohasebApp({super.key});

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
        ),
        useMaterial3: true,
      ),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: HomeScreen(),
      ),
    );
  }
}

class Branch {
  const Branch(this.name, this.prefix);

  final String name;
  final String prefix;
}

class InvoiceLine {
  const InvoiceLine({
    required this.name,
    required this.quantity,
    required this.freeQuantity,
    required this.price,
  });

  final String name;
  final double quantity;
  final double freeQuantity;
  final double price;

  double get total => quantity * price;

  Map<String, dynamic> toJson() => {
        'name': name,
        'quantity': quantity,
        'freeQuantity': freeQuantity,
        'price': price,
      };

  factory InvoiceLine.fromJson(Map<String, dynamic> json) {
    return InvoiceLine(
      name: json['name'] as String? ?? '',
      quantity: (json['quantity'] as num?)?.toDouble() ?? 0,
      freeQuantity: (json['freeQuantity'] as num?)?.toDouble() ?? 0,
      price: (json['price'] as num?)?.toDouble() ?? 0,
    );
  }
}

class SalesInvoice {
  const SalesInvoice({
    required this.number,
    required this.branch,
    required this.createdAt,
    required this.lines,
  });

  final String number;
  final String branch;
  final DateTime createdAt;
  final List<InvoiceLine> lines;

  double get total => lines.fold(0, (sum, line) => sum + line.total);

  Map<String, dynamic> toJson() => {
        'number': number,
        'branch': branch,
        'createdAt': createdAt.toIso8601String(),
        'lines': lines.map((line) => line.toJson()).toList(),
      };

  factory SalesInvoice.fromJson(Map<String, dynamic> json) {
    final rawLines = json['lines'] as List<dynamic>? ?? const [];
    return SalesInvoice(
      number: json['number'] as String? ?? '',
      branch: json['branch'] as String? ?? '',
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
      lines: rawLines
          .whereType<Map<String, dynamic>>()
          .map(InvoiceLine.fromJson)
          .toList(),
    );
  }
}

class InvoiceStore {
  static const _invoicesKey = 'mohaseb_invoices_v1';

  static Future<List<SalesInvoice>> loadInvoices() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_invoicesKey);
    if (raw == null || raw.isEmpty) return [];

    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('صيغة الفواتير المحفوظة غير صالحة.');
    }
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(SalesInvoice.fromJson)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  static Future<void> saveInvoice(SalesInvoice invoice) async {
    final invoices = await loadInvoices();
    invoices.insert(0, invoice);
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setString(
      _invoicesKey,
      jsonEncode(invoices.map((item) => item.toJson()).toList()),
    );
    if (!saved) throw Exception('تعذر حفظ الفاتورة على الجهاز.');
  }

  static Future<String> nextNumber(String prefix) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'seq_${prefix.toLowerCase()}';
    final next = (prefs.getInt(key) ?? 0) + 1;
    final saved = await prefs.setInt(key, next);
    if (!saved) throw Exception('تعذر حفظ تسلسل الفواتير.');
    return '$prefix-${next.toString().padLeft(4, '0')}';
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _branches = [
    Branch('المخزن الرئيسي', 'A'),
    Branch('مخزن الدباب', 'B'),
    Branch('مخزن محمد قيس', 'C'),
  ];

  int _branchIndex = 0;
  List<SalesInvoice> _invoices = [];
  String? _loadError;

  Branch get _branch => _branches[_branchIndex];

  @override
  void initState() {
    super.initState();
    _loadInvoices();
  }

  Future<void> _loadInvoices() async {
    try {
      final invoices = await InvoiceStore.loadInvoices();
      if (!mounted) return;
      setState(() {
        _invoices = invoices;
        _loadError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loadError = error.toString());
    }
  }

  Future<void> _openSales() async {
    final invoice = await Navigator.of(context).push<SalesInvoice>(
      MaterialPageRoute(
        builder: (_) => SalesScreen(branch: _branch),
      ),
    );
    if (invoice != null) await _loadInvoices();
  }

  Future<void> _openInvoiceList() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => InvoiceListScreen(invoices: _invoices),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'محاسب برو السحابي',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'تحديث الفواتير',
            icon: const Icon(Icons.refresh),
            onPressed: _loadInvoices,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: GridView.count(
              shrinkWrap: true,
              crossAxisCount: 2,
              childAspectRatio: 1.4,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              children: [
                _HomeCard(
                  title: 'المبيعات',
                  icon: Icons.shopping_cart_checkout,
                  onTap: _openSales,
                ),
                _HomeCard(
                  title: 'الفواتير (${_invoices.length})',
                  icon: Icons.receipt_long,
                  onTap: _openInvoiceList,
                ),
                _HomeCard(
                  title: 'قبض / صرف',
                  icon: Icons.payments_outlined,
                  onTap: () => _showInfo('إدارة سندات القبض والصرف'),
                ),
                _HomeCard(
                  title: 'المشتريات',
                  icon: Icons.add_shopping_cart,
                  onTap: () => _showInfo('إدارة فواتير المشتريات'),
                ),
              ],
            ),
          ),
          if (_loadError != null)
            MaterialBanner(
              content: Text('تعذر تحميل الفواتير: $_loadError'),
              actions: [
                TextButton(onPressed: _loadInvoices, child: const Text('إعادة')),
              ],
            ),
          Expanded(
            child: ListView(
              children: [
                for (final title in const [
                  'عمليات مخزنية',
                  'قيود وحسابات',
                  'الأصناف والعملاء',
                  'العملات',
                  'التقارير',
                ])
                  Card(
                    margin:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                    child: ListTile(
                      title: Text(title),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () => _showInfo(title),
                    ),
                  ),
              ],
            ),
          ),
          Container(
            color: _blue,
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  tooltip: 'الفرع السابق',
                  icon: const Icon(Icons.chevron_right, color: Colors.white),
                  onPressed: () => setState(() {
                    _branchIndex =
                        (_branchIndex - 1 + _branches.length) % _branches.length;
                  }),
                ),
                Text(
                  '${_branch.name} (${_branch.prefix})',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                IconButton(
                  tooltip: 'الفرع التالي',
                  icon: const Icon(Icons.chevron_left, color: Colors.white),
                  onPressed: () => setState(() {
                    _branchIndex = (_branchIndex + 1) % _branches.length;
                  }),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showInfo(String title) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$title — هذه الشاشة غير مفعّلة بعد.')),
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
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 40, color: _blue),
            const SizedBox(height: 8),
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
}

class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key, required this.branch});

  final Branch branch;

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  final _nameController = TextEditingController();
  final _quantityController = TextEditingController();
  final _freeController = TextEditingController();
  final _priceController = TextEditingController();
  final List<InvoiceLine> _lines = [];
  bool _saving = false;

  double get _total => _lines.fold(0, (sum, line) => sum + line.total);

  @override
  void dispose() {
    _nameController.dispose();
    _quantityController.dispose();
    _freeController.dispose();
    _priceController.dispose();
    super.dispose();
  }

  void _addLine() {
    final name = _nameController.text.trim();
    final quantity = double.tryParse(_quantityController.text);
    final freeQuantity = double.tryParse(_freeController.text) ?? 0;
    final price = double.tryParse(_priceController.text);

    if (name.isEmpty ||
        quantity == null ||
        quantity <= 0 ||
        freeQuantity < 0 ||
        price == null ||
        price < 0) {
      _showMessage('أدخل اسم الصنف وكمية وسعرًا صالحًا.');
      return;
    }

    setState(() {
      _lines.add(
        InvoiceLine(
          name: name,
          quantity: quantity,
          freeQuantity: freeQuantity,
          price: price,
        ),
      );
      _nameController.clear();
      _quantityController.clear();
      _freeController.clear();
      _priceController.clear();
    });
  }

  Future<void> _saveInvoice() async {
    if (_lines.isEmpty) {
      _showMessage('أضف صنفًا واحدًا على الأقل قبل الحفظ.');
      return;
    }

    setState(() => _saving = true);
    try {
      final number = await InvoiceStore.nextNumber(widget.branch.prefix);
      final invoice = SalesInvoice(
        number: number,
        branch: widget.branch.name,
        createdAt: DateTime.now(),
        lines: List.unmodifiable(_lines),
      );
      await InvoiceStore.saveInvoice(invoice);
      if (!mounted) return;
      Navigator.of(context).pop(invoice);
    } catch (error) {
      if (!mounted) return;
      _showMessage('تعذر حفظ الفاتورة: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('فاتورة مبيعات جديدة')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    TextField(
                      controller: _nameController,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'اسم الصنف',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _numberField(
                            _quantityController,
                            'الكمية',
                            allowDecimal: true,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _numberField(
                            _freeController,
                            'مجاني',
                            allowDecimal: true,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _numberField(
                            _priceController,
                            'السعر',
                            allowDecimal: true,
                          ),
                        ),
                        IconButton(
                          tooltip: 'إضافة الصنف',
                          icon: const Icon(Icons.add_circle, color: _blue),
                          onPressed: _addLine,
                        ),
                      ],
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
                          vertical: 4,
                        ),
                        child: ListTile(
                          title: Text(line.name),
                          subtitle: Text(
                            'كمية: ${_formatNumber(line.quantity)}'
                            ' | مجاني: ${_formatNumber(line.freeQuantity)}'
                            ' | السعر: ${_formatNumber(line.price)}',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _formatNumber(line.total),
                                style:
                                    const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              IconButton(
                                tooltip: 'حذف الصنف',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () =>
                                    setState(() => _lines.removeAt(index)),
                              ),
                            ],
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
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'الإجمالي (دون احتساب المجاني)',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '${_formatNumber(_total)} ريال',
                        style: const TextStyle(
                          color: _blue,
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _saving ? null : _saveInvoice,
                      icon: const Icon(Icons.save),
                      label: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ الفاتورة'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _numberField(
    TextEditingController controller,
    String label, {
    required bool allowDecimal,
  }) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.numberWithOptions(decimal: allowDecimal),
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(labelText: label, isDense: true),
    );
  }
}

class InvoiceListScreen extends StatelessWidget {
  const InvoiceListScreen({super.key, required this.invoices});

  final List<SalesInvoice> invoices;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الفواتير المحفوظة')),
      body: invoices.isEmpty
          ? const Center(child: Text('لا توجد فواتير محفوظة بعد.'))
          : ListView.builder(
              itemCount: invoices.length,
              itemBuilder: (context, index) {
                final invoice = invoices[index];
                return Card(
                  margin:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  child: ListTile(
                    title: Text(invoice.number),
                    subtitle: Text(
                      '${invoice.branch} | '
                      '${invoice.createdAt.toLocal().toString().substring(0, 16)}'
                      ' | ${invoice.lines.length} أصناف',
                    ),
                    trailing: Text(
                      '${_formatNumber(invoice.total)} ريال',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => ReceiptScreen(invoice: invoice),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class ReceiptScreen extends StatefulWidget {
  const ReceiptScreen({super.key, required this.invoice});

  final SalesInvoice invoice;

  @override
  State<ReceiptScreen> createState() => _ReceiptScreenState();
}

class _ReceiptScreenState extends State<ReceiptScreen> {
  final _receiptKey = GlobalKey();
  bool _printing = false;

  Future<void> _printReceipt() async {
    setState(() => _printing = true);
    try {
      final renderObject =
          _receiptKey.currentContext?.findRenderObject();
      if (renderObject is! RenderRepaintBoundary) {
        throw StateError('تعذر تجهيز صورة الفاتورة للطباعة.');
      }

      final ui.Image image = await renderObject.toImage(pixelRatio: 2.5);
      try {
        final ByteData? data =
            await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) throw StateError('تعذر تحويل الفاتورة إلى صورة.');
        final decoded = img.decodeImage(data.buffer.asUint8List());
        if (decoded == null) throw StateError('تعذر قراءة صورة الفاتورة.');

        final resized = img.copyResize(decoded, width: 384);
        final profile = await CapabilityProfile.load();
        final generator = Generator(PaperSize.mm58, profile);
        final bytes = <int>[
          ...generator.image(resized),
          ...generator.feed(2),
          ...generator.cut(),
        ];
        final sent = await PrintBluetoothThermal.writeBytes(bytes);
        if (!sent) throw StateError('لم تقبل الطابعة بيانات الفاتورة.');
      } finally {
        image.dispose();
      }
      if (mounted) _showMessage('أُرسلت الفاتورة إلى الطابعة.');
    } catch (error) {
      if (mounted) {
        _showMessage('تعذرت الطباعة. تحقق من اتصال الطابعة: $error');
      }
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final invoice = widget.invoice;
    return Scaffold(
      appBar: AppBar(
        title: Text('فاتورة ${invoice.number}'),
        actions: [
          IconButton(
            tooltip: 'طباعة حرارية',
            onPressed: _printing ? null : _printReceipt,
            icon: _printing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.print),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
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
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  const Divider(),
                  Text('رقم الفاتورة: ${invoice.number}'),
                  Text('الفرع: ${invoice.branch}'),
                  Text(
                    'التاريخ: ${invoice.createdAt.toLocal().toString().substring(0, 16)}',
                  ),
                  const SizedBox(height: 12),
                  for (final line in invoice.lines)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            line.name,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            '${_formatNumber(line.quantity)} × '
                            '${_formatNumber(line.price)} = '
                            '${_formatNumber(line.total)} ريال',
                          ),
                          if (line.freeQuantity > 0)
                            Text(
                              'مجاني: ${_formatNumber(line.freeQuantity)}',
                            ),
                          const Divider(height: 10),
                        ],
                      ),
                    ),
                  Text(
                    'الإجمالي: ${_formatNumber(invoice.total)} ريال',
                    textAlign: TextAlign.left,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _formatNumber(double value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toStringAsFixed(2);
}
