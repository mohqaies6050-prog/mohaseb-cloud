import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image/image.dart' as img;
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';

import '../models/accounting_models.dart';
import '../services/erp_engine.dart';

const _blue = Color(0xFF0D63A5);

class InvoiceScreen extends StatefulWidget {
  const InvoiceScreen({
    super.key,
    required this.isSale,
    this.isReturn = false,
  });

  final bool isSale;
  final bool isReturn;

  @override
  State<InvoiceScreen> createState() => _InvoiceScreenState();
}

class _InvoiceScreenState extends State<InvoiceScreen> {
  final _engine = ErpEngine.instance;
  final _printKey = GlobalKey();
  final _discount = TextEditingController(text: '0');
  final _tax = TextEditingController(text: '0');
  final _fees = TextEditingController(text: '0');
  final _paid = TextEditingController(text: '0');
  final _notes = TextEditingController();
  final List<InvoiceLine> _lines = [];
  late String _warehouse;
  late String _currency;
  late AccountModel _party;
  late AccountModel _cashbox;
  bool _isCredit = true;
  bool _isReturn = false;
  bool _saving = false;
  String? _docNo;

  List<AccountModel> get _parties => _engine.accounts
      .where(
        (account) =>
            account.category == (widget.isSale ? 'CUSTOMERS' : 'SUPPLIERS') &&
            account.currency == _currency,
      )
      .toList();

  List<AccountModel> get _cashboxes => _engine.accounts
      .where(
        (account) =>
            account.category == 'CASHBOX' && account.currency == _currency,
      )
      .toList();

  List<ProductModel> get _warehouseProducts => _engine.products;

  double get _itemsTotal =>
      _lines.fold<double>(0, (sum, line) => sum + line.subtotal);
  double get _discountValue => double.tryParse(_discount.text) ?? 0;
  double get _taxValue => double.tryParse(_tax.text) ?? 0;
  double get _feesValue => double.tryParse(_fees.text) ?? 0;
  double get _paidAmount =>
      _isCredit ? double.tryParse(_paid.text) ?? 0 : _netTotal;
  double get _netTotal {
    final afterDiscount = _itemsTotal - _discountValue;
    return afterDiscount + afterDiscount * _taxValue / 100 + _feesValue;
  }

  double get _remaining => _netTotal - _paidAmount;

  @override
  void initState() {
    super.initState();
    _warehouse = _engine.currentUser.allowedWarehouse;
    _currency = 'YER_OLD';
    _party = _partyFallback;
    _cashbox = _cashboxFallback;
    _isReturn = widget.isReturn;
    for (final controller in [_discount, _tax, _fees]) {
      controller.addListener(_refreshTotals);
    }
    _paid.addListener(_refreshTotals);
  }

  AccountModel get _partyFallback {
    final existing = _engine.accounts.where(
      (account) =>
          account.category == (widget.isSale ? 'CUSTOMERS' : 'SUPPLIERS'),
    );
    if (existing.isNotEmpty) return existing.first;
    return AccountModel(
      id: '',
      name: 'اختر ${widget.isSale ? 'عميلًا' : 'موردًا'}',
      category: widget.isSale ? 'CUSTOMERS' : 'SUPPLIERS',
      currency: _currency,
    );
  }

  AccountModel get _cashboxFallback {
    final preferred = _engine.cashboxByName(
      _engine.currentUser.allowedCashbox,
      _currency,
    );
    return preferred;
  }

  void _refreshTotals() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _discount.dispose();
    _tax.dispose();
    _fees.dispose();
    _paid.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _addParty() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('إضافة ${widget.isSale ? 'عميل' : 'مورد'}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'الاسم'),
              ),
              if (widget.isSale)
                TextField(
                  controller: phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'رقم الجوال'),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    if (saved == true && name.text.trim().isNotEmpty) {
      try {
        await _engine.saveCustomer(
          name: name.text,
          phone: phone.text,
          category: widget.isSale ? 'CUSTOMERS' : 'SUPPLIERS',
          currency: _currency,
        );
        if (mounted) {
          setState(() {
            _party = _engine.accounts.lastWhere(
              (account) =>
                  account.name == name.text.trim() &&
                  account.category ==
                      (widget.isSale ? 'CUSTOMERS' : 'SUPPLIERS') &&
                  account.currency == _currency,
            );
          });
        }
      } catch (error) {
        _message('تعذرت إضافة الحساب: $error');
      }
    }
    name.dispose();
    phone.dispose();
  }

  Future<void> _addLine() async {
    if (_warehouseProducts.isEmpty) {
      _message('أضف الأصناف من شاشة حركة المخزون أولًا.');
      return;
    }
    var selected = _warehouseProducts.first;
    final quantity = TextEditingController(text: '1');
    final free = TextEditingController(text: '0');
    final price = TextEditingController(
      text:
          (widget.isSale ? selected.salePrice : selected.costPrice).toString(),
    );
    final result = await showDialog<InvoiceLine>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, updateDialog) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('إضافة صنف'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<ProductModel>(
                    value: selected,
                    decoration: const InputDecoration(labelText: 'الصنف'),
                    items: _warehouseProducts
                        .map(
                          (product) => DropdownMenuItem(
                            value: product,
                            child: Text(
                              '${product.name} · متاح ${product.warehouseQty[_warehouse] ?? 0}',
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (product) {
                      if (product == null) return;
                      updateDialog(() {
                        selected = product;
                        price.text = (widget.isSale
                                ? product.salePrice
                                : product.costPrice)
                            .toString();
                      });
                    },
                  ),
                  TextField(
                    controller: quantity,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: 'الكمية'),
                  ),
                  TextField(
                    controller: free,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration:
                        const InputDecoration(labelText: 'الكمية المجانية'),
                  ),
                  TextField(
                    controller: price,
                    enabled: _engine.currentUser.isAdmin || !widget.isSale,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: 'سعر الوحدة'),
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
                onPressed: () {
                  final qty = double.tryParse(quantity.text);
                  final freeQty = double.tryParse(free.text) ?? 0;
                  final unitPrice = double.tryParse(price.text);
                  if (qty == null ||
                      qty <= 0 ||
                      freeQty < 0 ||
                      unitPrice == null ||
                      unitPrice < 0) {
                    return;
                  }
                  Navigator.pop(
                    context,
                    InvoiceLine(
                      productId: selected.id,
                      productName: selected.name,
                      qty: qty,
                      freeQty: freeQty,
                      price: unitPrice,
                      costPrice: selected.costPrice,
                    ),
                  );
                },
                child: const Text('إضافة'),
              ),
            ],
          ),
        ),
      ),
    );
    quantity.dispose();
    free.dispose();
    price.dispose();
    if (result != null && mounted) setState(() => _lines.add(result));
  }

  Future<void> _saveInvoice() async {
    if (_party.id.isEmpty) {
      _message('اختر عميلًا أو موردًا مسجلًا.');
      return;
    }
    if (_lines.isEmpty) {
      _message('أضف صنفًا واحدًا على الأقل.');
      return;
    }
    setState(() => _saving = true);
    try {
      final number = await _engine.postInvoice(
        isSale: widget.isSale,
        isReturn: _isReturn,
        warehouse: _warehouse,
        customer: _party,
        cashbox: _cashbox,
        currency: _currency,
        lines: _lines,
        discount: _discountValue,
        taxPercent: _taxValue,
        extraFees: _feesValue,
        paidAmount: _paidAmount,
        notes: _notes.text,
      );
      if (!mounted) return;
      setState(() => _docNo = number);
      await _showNotifyPrompt(number);
    } catch (error) {
      if (mounted) _message('تعذر ترحيل الفاتورة: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _showNotifyPrompt(String number) async {
    final shouldSend = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('تم حفظ المستند $number'),
          content: Text(
            'الصافي ${_netTotal.toStringAsFixed(2)} $_currency\n'
            'المتبقي ${_remaining.toStringAsFixed(2)} $_currency',
          ),
          actions: [
            TextButton.icon(
              onPressed: () async {
                await _printThermalReceipt();
                if (context.mounted) Navigator.pop(context, false);
              },
              icon: const Icon(Icons.print),
              label: const Text('طباعة'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('لاحقًا'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.send),
              label: const Text('إشعار المدير'),
            ),
          ],
        ),
      ),
    );
    if (shouldSend == true && mounted) {
      await _notifyManager(number);
    }
  }

  Future<void> _notifyManager(String number) async {
    final channel = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.chat, color: Colors.green),
              title: const Text('WhatsApp'),
              onTap: () => Navigator.pop(context, 'whatsapp'),
            ),
            ListTile(
              leading: const Icon(Icons.sms, color: _blue),
              title: const Text('SMS'),
              onTap: () => Navigator.pop(context, 'sms'),
            ),
          ],
        ),
      ),
    );
    if (channel == null) return;
    try {
      await _engine.sendManagerAlert(
        channel: channel,
        operation: widget.isSale ? 'فاتورة مبيعات' : 'فاتورة مشتريات',
        documentNumber: number,
        amount: _netTotal,
        currency: _currency,
        cashbox: _cashbox,
      );
    } catch (error) {
      _message('تعذر فتح الإشعار: $error');
    }
  }

  Future<void> _printThermalReceipt() async {
    final render = _printKey.currentContext?.findRenderObject();
    if (render is! RenderRepaintBoundary) {
      _message('تعذر تجهيز الفاتورة للطباعة.');
      return;
    }
    try {
      final image = await render.toImage(pixelRatio: 2.5);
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
      _message('تم إرسال الفاتورة إلى الطابعة.');
    } catch (error) {
      _message('تعذرت الطباعة: $error');
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final currencies = ErpEngine.currencyNames.keys.toList();
    final parties = _parties;
    final cashboxes = _cashboxes;
    if (cashboxes.isNotEmpty &&
        !cashboxes.any((account) => account.id == _cashbox.id)) {
      _cashbox = cashboxes.firstWhere(
        (account) => account.name == _engine.currentUser.allowedCashbox,
        orElse: () => cashboxes.first,
      );
    }
    if (parties.isNotEmpty &&
        !parties.any((account) => account.id == _party.id)) {
      _party = parties.first;
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isSale ? 'فاتورة مبيعات' : 'فاتورة مشتريات'),
        actions: [
          if (_docNo != null)
            IconButton(
              tooltip: 'طباعة حرارية',
              onPressed: _printThermalReceipt,
              icon: const Icon(Icons.print),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: true, label: Text('آجل')),
                      ButtonSegment(value: false, label: Text('نقدي')),
                    ],
                    selected: {_isCredit},
                    onSelectionChanged: (value) =>
                        setState(() => _isCredit = value.first),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('مرتجع رسمي'),
                    value: _isReturn,
                    onChanged: (value) =>
                        setState(() => _isReturn = value ?? false),
                  ),
                  DropdownButtonFormField<String>(
                    value: _warehouse,
                    decoration: const InputDecoration(labelText: 'المخزن'),
                    items: _engine.warehouses
                        .where((warehouse) =>
                            _engine.currentUser.isAdmin ||
                            warehouse == _engine.currentUser.allowedWarehouse)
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
                  DropdownButtonFormField<String>(
                    value: _currency,
                    decoration: const InputDecoration(labelText: 'العملة'),
                    items: currencies
                        .map(
                          (currency) => DropdownMenuItem(
                            value: currency,
                            child: Text(
                              '${ErpEngine.currencyNames[currency]} ($currency)',
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        _currency = value;
                        _party = _partyFallback;
                        _cashbox = _cashboxFallback;
                      });
                    },
                  ),
                  DropdownButtonFormField<String>(
                    value: cashboxes.any((item) => item.id == _cashbox.id)
                        ? _cashbox.id
                        : null,
                    decoration: const InputDecoration(labelText: 'الصندوق'),
                    items: cashboxes
                        .where((account) =>
                            _engine.currentUser.isAdmin ||
                            account.name == _engine.currentUser.allowedCashbox)
                        .map(
                          (account) => DropdownMenuItem(
                            value: account.id,
                            child: Text(account.name),
                          ),
                        )
                        .toList(),
                    onChanged: _engine.currentUser.isAdmin
                        ? (id) {
                            if (id == null) return;
                            setState(() => _cashbox = _engine.accountById(id));
                          }
                        : null,
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: parties.any((item) => item.id == _party.id)
                              ? _party.id
                              : null,
                          decoration: InputDecoration(
                            labelText: widget.isSale ? 'العميل' : 'المورد',
                          ),
                          items: parties
                              .map(
                                (account) => DropdownMenuItem(
                                  value: account.id,
                                  child: Text(account.name),
                                ),
                              )
                              .toList(),
                          onChanged: (id) {
                            if (id == null) return;
                            setState(() => _party = _engine.accountById(id));
                          },
                        ),
                      ),
                      IconButton(
                        tooltip: 'إضافة حساب',
                        onPressed: _addParty,
                        icon: const Icon(Icons.person_add_alt_1, color: _blue),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                ListTile(
                  title: const Text('تفاصيل الأصناف'),
                  trailing: IconButton(
                    tooltip: 'إضافة صنف',
                    onPressed: _addLine,
                    icon: const Icon(Icons.add_circle, color: _blue),
                  ),
                ),
                if (_lines.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('لم تتم إضافة أصناف بعد.'),
                  ),
                for (var index = 0; index < _lines.length; index++)
                  ListTile(
                    title: Text(_lines[index].productName),
                    subtitle: Text(
                      'كمية ${_lines[index].qty} · مجاني ${_lines[index].freeQty} · '
                      '${_lines[index].price} × ${_lines[index].qty}',
                    ),
                    trailing: IconButton(
                      tooltip: 'إزالة قبل الترحيل',
                      onPressed: () => setState(() => _lines.removeAt(index)),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  _numberInput(_discount, 'الخصم'),
                  _numberInput(_tax, 'الضريبة %'),
                  _numberInput(_fees, 'رسوم أخرى'),
                  if (_isCredit) _numberInput(_paid, 'المبلغ المدفوع'),
                  TextField(
                    controller: _notes,
                    decoration: const InputDecoration(labelText: 'ملاحظات'),
                  ),
                  const Divider(height: 24),
                  _totalRow('إجمالي الأصناف', _itemsTotal),
                  _totalRow('الصافي', _netTotal, strong: true),
                  _totalRow('المتبقي', _remaining),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _saving ? null : _saveInvoice,
                      icon: const Icon(Icons.check_circle_outline),
                      label: Text(
                        _saving ? 'جارٍ الترحيل...' : 'حفظ وترحيل الفاتورة',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          RepaintBoundary(
            key: _printKey,
            child: Container(
              width: 360,
              color: Colors.white,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _engine.companyName,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Divider(),
                  Text('المستند: ${_docNo ?? 'معاينة'}'),
                  Text('العميل/المورد: ${_party.name}'),
                  Text('المخزن: $_warehouse'),
                  for (final line in _lines)
                    Text(
                      '${line.productName} · ${line.qty}+${line.freeQty} × ${line.price}',
                    ),
                  Text(
                    'الإجمالي: ${_netTotal.toStringAsFixed(2)} $_currency',
                    textAlign: TextAlign.left,
                    style: const TextStyle(fontWeight: FontWeight.bold),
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

class VoucherScreen extends StatefulWidget {
  const VoucherScreen({super.key});

  @override
  State<VoucherScreen> createState() => _VoucherScreenState();
}

class _VoucherScreenState extends State<VoucherScreen> {
  final _engine = ErpEngine.instance;
  final _description = TextEditingController();
  final _lineDescription = TextEditingController();
  final _lineAmount = TextEditingController();
  final List<VoucherLine> _lines = [];
  String _currency = 'YER_OLD';
  bool _isReceipt = true;
  late AccountModel _cashbox;
  AccountModel? _selectedAccount;
  bool _saving = false;

  List<AccountModel> get _cashboxes => _engine.accounts
      .where((account) =>
          account.category == 'CASHBOX' && account.currency == _currency)
      .toList();
  List<AccountModel> get _accounts => _engine.accounts
      .where((account) =>
          account.category != 'CASHBOX' && account.currency == _currency)
      .toList();

  @override
  void initState() {
    super.initState();
    _cashbox = _engine.cashboxByName(
      _engine.currentUser.allowedCashbox,
      _currency,
    );
  }

  @override
  void dispose() {
    _description.dispose();
    _lineDescription.dispose();
    _lineAmount.dispose();
    super.dispose();
  }

  double get _total => _lines.fold<double>(0, (sum, line) => sum + line.amount);

  void _addLine() {
    final account = _selectedAccount;
    final amount = double.tryParse(_lineAmount.text);
    if (account == null || amount == null || amount <= 0) {
      _message('اختر حسابًا وأدخل مبلغًا موجبًا.');
      return;
    }
    setState(() {
      _lines.add(
        VoucherLine(
          accountId: account.id,
          amount: amount,
          description: _lineDescription.text.trim(),
        ),
      );
      _lineAmount.clear();
      _lineDescription.clear();
    });
  }

  Future<void> _save() async {
    if (_lines.isEmpty) {
      _message('أضف سطر قيد واحدًا على الأقل.');
      return;
    }
    setState(() => _saving = true);
    try {
      final docNo = await _engine.postVoucher(
        isReceipt: _isReceipt,
        currency: _currency,
        cashbox: _cashbox,
        description: _description.text.trim(),
        lines: List<VoucherLine>.unmodifiable(_lines),
      );
      if (!mounted) return;
      final notify = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('تم حفظ السند $docNo'),
          content: Text('المجموع: ${_total.toStringAsFixed(2)} $_currency'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إغلاق'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.chat),
              label: const Text('WhatsApp للمدير'),
            ),
          ],
        ),
      );
      if (notify == true && mounted) {
        await _engine.sendManagerAlert(
          channel: 'whatsapp',
          operation: _isReceipt ? 'سند قبض' : 'سند صرف',
          documentNumber: docNo,
          amount: _total,
          currency: _currency,
          cashbox: _cashbox,
        );
      }
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _message('تعذر حفظ السند: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final cashboxes = _cashboxes;
    final accounts = _accounts;
    if (cashboxes.isNotEmpty &&
        !cashboxes.any((account) => account.id == _cashbox.id)) {
      _cashbox = cashboxes.firstWhere(
        (account) => account.name == _engine.currentUser.allowedCashbox,
        orElse: () => cashboxes.first,
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('سندات القبض والصرف')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('قبض')),
              ButtonSegment(value: false, label: Text('صرف')),
            ],
            selected: {_isReceipt},
            onSelectionChanged: (value) =>
                setState(() => _isReceipt = value.first),
          ),
          DropdownButtonFormField<String>(
            value: _currency,
            decoration: const InputDecoration(labelText: 'العملة'),
            items: ErpEngine.currencyNames.keys
                .map(
                  (currency) => DropdownMenuItem(
                    value: currency,
                    child: Text(ErpEngine.currencyNames[currency]!),
                  ),
                )
                .toList(),
            onChanged: (currency) {
              if (currency == null) return;
              setState(() {
                _currency = currency;
                _cashbox = _engine.cashboxByName(
                  _engine.currentUser.allowedCashbox,
                  currency,
                );
                _selectedAccount = null;
              });
            },
          ),
          DropdownButtonFormField<String>(
            value: cashboxes.any((account) => account.id == _cashbox.id)
                ? _cashbox.id
                : null,
            decoration: const InputDecoration(labelText: 'الصندوق'),
            items: cashboxes
                .where((account) =>
                    _engine.currentUser.isAdmin ||
                    account.name == _engine.currentUser.allowedCashbox)
                .map(
                  (account) => DropdownMenuItem(
                    value: account.id,
                    child: Text(account.name),
                  ),
                )
                .toList(),
            onChanged: _engine.currentUser.isAdmin
                ? (id) {
                    if (id != null) {
                      setState(() => _cashbox = _engine.accountById(id));
                    }
                  }
                : null,
          ),
          TextField(
            controller: _description,
            decoration: const InputDecoration(labelText: 'البيان العام'),
          ),
          const Divider(height: 28),
          DropdownButtonFormField<String>(
            value: accounts.any((account) => account.id == _selectedAccount?.id)
                ? _selectedAccount!.id
                : null,
            decoration: const InputDecoration(labelText: 'الحساب المقابل'),
            items: accounts
                .map(
                  (account) => DropdownMenuItem(
                    value: account.id,
                    child: Text('${account.name} · ${account.category}'),
                  ),
                )
                .toList(),
            onChanged: (id) => setState(
              () => _selectedAccount =
                  accounts.where((account) => account.id == id).firstOrNull,
            ),
          ),
          TextField(
            controller: _lineDescription,
            decoration: const InputDecoration(labelText: 'بيان القيد'),
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _lineAmount,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'المبلغ'),
                ),
              ),
              IconButton(
                onPressed: _addLine,
                icon: const Icon(Icons.add_circle, color: _blue),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (var index = 0; index < _lines.length; index++)
            Card(
              child: ListTile(
                title: Text(
                  _engine.accountById(_lines[index].accountId).name,
                ),
                subtitle: Text(
                  _lines[index].description.isEmpty
                      ? 'قيد ${index + 1}'
                      : _lines[index].description,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${_lines[index].amount.toStringAsFixed(2)} $_currency',
                    ),
                    IconButton(
                      onPressed: () => setState(() => _lines.removeAt(index)),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
              ),
            ),
          const Divider(height: 24),
          Text(
            'المجموع: ${_total.toStringAsFixed(2)} $_currency',
            textAlign: TextAlign.left,
            style: const TextStyle(
              color: _blue,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: const Icon(Icons.save_outlined),
            label: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ السند'),
          ),
        ],
      ),
    );
  }
}

Widget _numberInput(TextEditingController controller, String label) =>
    TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label),
    );

Widget _totalRow(String label, double value, {bool strong = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontWeight: strong ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          Text(
            value.toStringAsFixed(2),
            style: TextStyle(
              color: strong ? _blue : null,
              fontWeight: strong ? FontWeight.bold : FontWeight.normal,
            ),
          ),
        ],
      ),
    );
