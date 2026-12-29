import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const KadeNayaApp());
}

class KadeNayaApp extends StatelessWidget {
  const KadeNayaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Kade Naya',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: Colors.teal,
        useMaterial3: true,
      ),
      home: const CustomerListPage(),
    );
  }
}

class Customer {
  final int id;
  final String name;
  final String? phone;
  final String? note;
  final double balance;

  Customer({
    required this.id,
    required this.name,
    this.phone,
    this.note,
    required this.balance,
  });
}

class CreditEntry {
  final int id;
  final int customerId;
  final String type; // 'credit' or 'payment'
  final double amount;
  final String? note;
  final DateTime createdAt;

  CreditEntry({
    required this.id,
    required this.customerId,
    required this.type,
    required this.amount,
    this.note,
    required this.createdAt,
  });

  factory CreditEntry.fromMap(Map<String, Object?> map) {
    return CreditEntry(
      id: map['id'] as int,
      customerId: map['customer_id'] as int,
      type: map['type'] as String,
      amount: (map['amount'] as num).toDouble(),
      note: map['note'] as String?,
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

class NayaDB {
  NayaDB._();
  static final NayaDB instance = NayaDB._();
  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, 'kade_naya.db');
    _db = await openDatabase(
      path,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE customers (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            phone TEXT,
            note TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE credit_entries (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            customer_id INTEGER NOT NULL,
            type TEXT NOT NULL,
            amount REAL NOT NULL,
            note TEXT,
            created_at TEXT NOT NULL,
            FOREIGN KEY (customer_id) REFERENCES customers (id) ON DELETE CASCADE
          )
        ''');
      },
    );
    return _db!;
  }

  Future<int> addCustomer({
    required String name,
    String? phone,
    String? note,
  }) async {
    final db = await database;
    return db.insert('customers', {
      'name': name.trim(),
      'phone': phone?.trim().isEmpty == true ? null : phone?.trim(),
      'note': note?.trim().isEmpty == true ? null : note?.trim(),
    });
  }

  Future<int> addEntry({
    required int customerId,
    required String type, // 'credit' or 'payment'
    required double amount,
    String? note,
    DateTime? date,
  }) async {
    final db = await database;
    final dt = date ?? DateTime.now();
    return db.insert('credit_entries', {
      'customer_id': customerId,
      'type': type,
      'amount': amount,
      'note': note?.trim().isEmpty == true ? null : note?.trim(),
      'created_at': dt.toIso8601String(),
    });
  }

  Future<List<Customer>> getCustomersWithBalances() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT
        c.id,
        c.name,
        c.phone,
        c.note,
        COALESCE(SUM(
          CASE
            WHEN e.type = 'credit' THEN e.amount
            WHEN e.type = 'payment' THEN -e.amount
            ELSE 0
          END
        ), 0) AS balance
      FROM customers c
      LEFT JOIN credit_entries e ON e.customer_id = c.id
      GROUP BY c.id
      ORDER BY c.name COLLATE NOCASE ASC
    ''');

    return rows
        .map(
          (r) => Customer(
            id: r['id'] as int,
            name: r['name'] as String,
            phone: r['phone'] as String?,
            note: r['note'] as String?,
            balance: (r['balance'] as num?)?.toDouble() ?? 0.0,
          ),
        )
        .toList();
  }

  Future<List<CreditEntry>> getEntriesForCustomer(int customerId) async {
    final db = await database;
    final rows = await db.query(
      'credit_entries',
      where: 'customer_id = ?',
      whereArgs: [customerId],
      orderBy: 'created_at DESC, id DESC',
    );
    return rows.map(CreditEntry.fromMap).toList();
  }
}

class CustomerListPage extends StatefulWidget {
  const CustomerListPage({super.key});

  @override
  State<CustomerListPage> createState() => _CustomerListPageState();
}

class _CustomerListPageState extends State<CustomerListPage> {
  List<Customer> _customers = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final list = await NayaDB.instance.getCustomersWithBalances();
    if (!mounted) return;
    setState(() {
      _customers = list;
      _loading = false;
    });
  }

  Future<void> _showAddCustomerDialog() async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Customer'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            TextField(
              controller: phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Phone (optional)'),
            ),
            TextField(
              controller: noteCtrl,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (saved != true || nameCtrl.text.trim().isEmpty) return;
    await NayaDB.instance.addCustomer(
      name: nameCtrl.text,
      phone: phoneCtrl.text,
      note: noteCtrl.text,
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final totalDebt = _customers.fold<double>(
      0,
      (sum, c) => sum + (c.balance > 0 ? c.balance : 0),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Kade Naya'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddCustomerDialog,
        icon: const Icon(Icons.person_add),
        label: const Text('Customer'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Card(
                  margin: const EdgeInsets.all(12),
                  child: ListTile(
                    title: const Text('Total Naya (Debt)'),
                    trailing: Text(
                      'Rs. ${totalDebt.toStringAsFixed(2)}',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: Colors.red.shade700,
                          ),
                    ),
                  ),
                ),
                Expanded(
                  child: _customers.isEmpty
                      ? const Center(child: Text('No customers yet'))
                      : ListView.separated(
                          itemCount: _customers.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (ctx, i) {
                            final c = _customers[i];
                            final isDebt = c.balance > 0;
                            return ListTile(
                              title: Text(c.name),
                              subtitle: Text(
                                [
                                  if (c.phone != null) c.phone!,
                                  if (c.note != null) c.note!,
                                ].join(' • '),
                              ),
                              trailing: Text(
                                'Rs. ${c.balance.toStringAsFixed(2)}',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: isDebt
                                      ? Colors.red.shade700
                                      : Colors.green.shade700,
                                ),
                              ),
                              onTap: () async {
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        CustomerDetailPage(customer: c),
                                  ),
                                );
                                await _load();
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}

class CustomerDetailPage extends StatefulWidget {
  final Customer customer;
  const CustomerDetailPage({super.key, required this.customer});

  @override
  State<CustomerDetailPage> createState() => _CustomerDetailPageState();
}

class _CustomerDetailPageState extends State<CustomerDetailPage> {
  List<CreditEntry> _entries = [];
  double _balance = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _balance = widget.customer.balance;
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final entries =
        await NayaDB.instance.getEntriesForCustomer(widget.customer.id);
    final customers = await NayaDB.instance.getCustomersWithBalances();
    final updated = customers.firstWhere(
      (c) => c.id == widget.customer.id,
      orElse: () => widget.customer,
    );
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _balance = updated.balance;
      _loading = false;
    });
  }

  String _fmtDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Future<void> _addEntry(String type) async {
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final isCredit = type == 'credit';
    DateTime selectedDate = DateTime.now();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(isCredit ? 'Add Naya (Credit)' : 'Record Payment'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: amountCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Amount (Rs.)'),
              ),
              TextField(
                controller: noteCtrl,
                decoration: const InputDecoration(
                  labelText: 'Note (e.g., Sugar 1kg / Cash)',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Date: ${_fmtDate(selectedDate)}'),
                  TextButton.icon(
                    icon: const Icon(Icons.calendar_today, size: 18),
                    label: const Text('Change'),
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: selectedDate,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) {
                        final now = DateTime.now();
                        setDialogState(() {
                          selectedDate = DateTime(
                            picked.year,
                            picked.month,
                            picked.day,
                            now.hour,
                            now.minute,
                            now.second,
                          );
                        });
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (saved != true) return;
    final amount = double.tryParse(amountCtrl.text.trim());
    if (amount == null || amount <= 0) return;

    await NayaDB.instance.addEntry(
      customerId: widget.customer.id,
      type: type,
      amount: amount,
      note: noteCtrl.text,
      date: selectedDate,
    );
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.customer.name)),
      body: Column(
        children: [
          Card(
            margin: const EdgeInsets.all(12),
            child: ListTile(
              title: const Text('Current Balance'),
              trailing: Text(
                'Rs. ${_balance.toStringAsFixed(2)}',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: _balance > 0
                          ? Colors.red.shade700
                          : Colors.green.shade700,
                    ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _addEntry('credit'),
                    icon: const Icon(Icons.add),
                    label: const Text('Add Naya'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _addEntry('payment'),
                    icon: const Icon(Icons.payments),
                    label: const Text('Payment'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _entries.isEmpty
                    ? const Center(child: Text('No entries yet'))
                    : ListView.separated(
                        itemCount: _entries.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (ctx, i) {
                          final e = _entries[i];
                          final isCredit = e.type == 'credit';
                          final dateShort = _fmtDate(e.createdAt);
                          return ListTile(
                            title: Text(
                              '${isCredit ? '+' : '-'} Rs. ${e.amount.toStringAsFixed(2)}',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: isCredit
                                    ? Colors.red.shade700
                                    : Colors.green.shade700,
                              ),
                            ),
                            subtitle: Text(
                              [
                                if (e.note != null && e.note!.isNotEmpty) e.note!,
                                'Date: $dateShort',
                              ].join(' • '),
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
