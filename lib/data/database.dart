import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'database.g.dart';

class Plans extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  IntColumn get durationMonths => integer().named('duration_months')();
  IntColumn get price => integer()();
  BoolColumn get isActive => boolean().named('is_active').withDefault(const Constant(true))();
}

@TableIndex(name: 'members_phone_idx', columns: {#phone})
class Members extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get phone => text()();
  TextColumn get joinDate => text().named('join_date')();
  TextColumn get notes => text().withDefault(const Constant(''))();
  BoolColumn get isArchived => boolean().named('is_archived').withDefault(const Constant(false))();
  TextColumn get createdAt => text().named('created_at')();

}

@TableIndex(name: 'memberships_end_date_idx', columns: {#endDate})
@TableIndex(name: 'memberships_member_id_idx', columns: {#memberId})
class Memberships extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get memberId => integer().named('member_id').references(Members, #id, onDelete: KeyAction.cascade)();
  TextColumn get planName => text().named('plan_name')();
  IntColumn get amountPaid => integer().named('amount_paid')();
  TextColumn get paymentMode => text().named('payment_mode').customConstraint("NOT NULL CHECK (payment_mode IN ('cash', 'upi', 'card', 'other'))")();
  TextColumn get startDate => text().named('start_date')();
  TextColumn get endDate => text().named('end_date')();
  TextColumn get createdAt => text().named('created_at')();

}

class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

@DriftDatabase(tables: [Plans, Members, Memberships, Settings])
class GymDatabase extends _$GymDatabase {
  GymDatabase() : super(driftDatabase(name: 'gym_manager'));
  GymDatabase.forTesting(super.e);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await batch((batch) => batch.insertAll(settings, [
        SettingsCompanion.insert(key: 'expiry_window_days', value: '3'),
        SettingsCompanion.insert(key: 'notify_time', value: '09:00'),
      ]));
    },
    beforeOpen: (details) async => customStatement('PRAGMA foreign_keys = ON'),
  );
}
