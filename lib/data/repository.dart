import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'database.dart';

enum MemberFilter { all, active, expiring, expired }

class MemberListItem {
  const MemberListItem(this.member, this.currentEndDate);
  final Member member;
  final String? currentEndDate;
}

class DashboardCounts {
  const DashboardCounts({required this.active, required this.expiring, required this.expired});
  final int active;
  final int expiring;
  final int expired;
}

class MemberExportRow {
  const MemberExportRow(this.member, this.currentMembership, this.history);
  final Member member;
  final Membership? currentMembership;
  final List<Membership> history;
}

class GymRepository {
  GymRepository(this.db);
  final GymDatabase db;

  Future<int> addMemberWithMembership({required String name, required String phone,
    required String joinDate, required String notes, required String createdAt,
    required String planName, required int amountPaid, required String paymentMode,
    required String startDate, required String endDate}) => db.transaction(() async {
      final id = await db.into(db.members).insert(MembersCompanion.insert(
        name: name, phone: phone, joinDate: joinDate, notes: Value(notes), createdAt: createdAt,
      ));
      await db.into(db.memberships).insert(MembershipsCompanion.insert(
        memberId: id, planName: planName, amountPaid: amountPaid, paymentMode: paymentMode,
        startDate: startDate, endDate: endDate, createdAt: createdAt,
      ));
      return id;
    });

  Future<int> renew({required int memberId, required String planName, required String startDate,
    required String endDate, required int amount, required String mode, required String createdAt}) =>
      db.into(db.memberships).insert(MembershipsCompanion.insert(
        memberId: memberId, planName: planName, amountPaid: amount, paymentMode: mode,
        startDate: startDate, endDate: endDate, createdAt: createdAt,
      ));

  Future<bool> undoLastMembership(int memberId) async {
    final latest = await (db.select(db.memberships)..where((m) => m.memberId.equals(memberId))
      ..orderBy([(m) => OrderingTerm.desc(m.id)])..limit(1)).getSingleOrNull();
    if (latest == null) return false;
    await (db.delete(db.memberships)..where((m) => m.id.equals(latest.id))).go();
    return true;
  }

  Stream<List<MemberListItem>> watchMembers(String query, MemberFilter filter,
      {required String today, int windowDays = 3}) {
    final endOfWindow = _addDays(today, windowDays);
    final joined = db.select(db.members).join([
      leftOuterJoin(db.memberships, db.memberships.memberId.equalsExp(db.members.id)),
    ])..where(db.members.isArchived.equals(false))
      ..addColumns([db.memberships.endDate.max()])
      ..groupBy([db.members.id])
      ..orderBy([OrderingTerm.asc(db.members.name)]);
    final normalized = query.trim().toLowerCase();
    if (normalized.isNotEmpty) {
      joined.where(db.members.name.lower().like('%$normalized%') | db.members.phone.like('%$query%'));
    }
    return joined.watch().map((rows) {
      final items = rows.map((row) => MemberListItem(
        row.readTable(db.members), row.read(db.memberships.endDate.max()),
      )).where((item) {
        final end = item.currentEndDate;
        if (filter == MemberFilter.all || end == null) return filter == MemberFilter.all;
        return switch (filter) {
          MemberFilter.all => true,
          MemberFilter.active => end.compareTo(endOfWindow) > 0,
          MemberFilter.expiring => end.compareTo(today) >= 0 && end.compareTo(endOfWindow) <= 0,
          MemberFilter.expired => end.compareTo(today) < 0,
        };
      }).toList();
      if (filter == MemberFilter.expiring) items.sort((a, b) => a.currentEndDate!.compareTo(b.currentEndDate!));
      return items;
    });
  }

  Stream<DashboardCounts> watchCounts(String today, int windowDays) =>
      watchMembers('', MemberFilter.all, today: today, windowDays: windowDays).map((rows) {
        var active = 0, expiring = 0, expired = 0;
        final endOfWindow = _addDays(today, windowDays);
        for (final row in rows) {
          final end = row.currentEndDate;
          if (end == null) continue;
          if (end.compareTo(today) < 0) {
            expired++;
          } else if (end.compareTo(endOfWindow) <= 0) {
            expiring++;
          } else {
            active++;
          }
        }
        return DashboardCounts(active: active, expiring: expiring, expired: expired);
      });

  Future<List<Membership>> membershipHistory(int memberId) => (db.select(db.memberships)
    ..where((m) => m.memberId.equals(memberId))
    ..orderBy([(m) => OrderingTerm.desc(m.endDate), (m) => OrderingTerm.desc(m.id)])).get();

  Future<Member?> getMember(int id) => (db.select(db.members)..where((m) => m.id.equals(id))).getSingleOrNull();

  Future<Membership?> currentMembership(int memberId) => (db.select(db.memberships)
    ..where((m) => m.memberId.equals(memberId))
    ..orderBy([(m) => OrderingTerm.desc(m.endDate), (m) => OrderingTerm.desc(m.id)])..limit(1)).getSingleOrNull();

  Future<int> updateMember({required int id, required String name, required String phone,
    required String joinDate, required String notes}) => (db.update(db.members)..where((m) => m.id.equals(id))).write(
      MembersCompanion(name: Value(name), phone: Value(phone), joinDate: Value(joinDate), notes: Value(notes)));

  Future<int> archiveMember(int id) => (db.update(db.members)..where((m) => m.id.equals(id)))
      .write(const MembersCompanion(isArchived: Value(true)));

  Future<int> createPlan({required String name, required int durationMonths, required int price}) =>
      db.into(db.plans).insert(PlansCompanion.insert(name: name, durationMonths: durationMonths, price: price));

  Future<List<Plan>> getPlans({bool includeArchived = true}) => (db.select(db.plans)
    ..where((p) => includeArchived ? const Constant(true) : p.isActive.equals(true))
    ..orderBy([(p) => OrderingTerm.asc(p.name)])).get();

  Future<int> updatePlan({required int id, required String name, required int durationMonths,
    required int price, required bool isActive}) => (db.update(db.plans)..where((p) => p.id.equals(id))).write(
      PlansCompanion(name: Value(name), durationMonths: Value(durationMonths), price: Value(price), isActive: Value(isActive)));

  Future<int> archivePlan(int id) => (db.update(db.plans)..where((p) => p.id.equals(id)))
      .write(const PlansCompanion(isActive: Value(false)));

  Future<String?> getSetting(String key) async => (await (db.select(db.settings)..where((s) => s.key.equals(key))).getSingleOrNull())?.value;

  Future<void> setSetting(String key, String value) async => db.into(db.settings).insertOnConflictUpdate(
    SettingsCompanion.insert(key: key, value: value));

  Future<List<MemberExportRow>> exportRows() async {
    final members = await (db.select(db.members)..orderBy([(m) => OrderingTerm.asc(m.id)])).get();
    final result = <MemberExportRow>[];
    for (final member in members) {
      final history = await membershipHistory(member.id);
      result.add(MemberExportRow(member, history.isEmpty ? null : history.first, history));
    }
    return result;
  }

  Future<void> seedDebugData({required String today}) async {
    if (kDebugMode) {
      await db.transaction(() async {
        for (var i = 0; i < 300; i++) {
          final expiry = _addDays(today, (i % 91) - 30);
          final id = await db.into(db.members).insert(MembersCompanion.insert(
            name: 'Debug Member ${i + 1}', phone: (9000000000 + i).toString(), joinDate: today,
            notes: const Value('Debug seed'), createdAt: today,
          ));
          await db.into(db.memberships).insert(MembershipsCompanion.insert(
            memberId: id, planName: 'Debug Plan', amountPaid: 1000 + i, paymentMode: 'cash',
            startDate: today, endDate: expiry, createdAt: today,
          ));
        }
      });
    }
  }
}

String _addDays(String date, int days) {
  final parts = date.split('-').map(int.parse).toList();
  final result = DateTime.utc(parts[0], parts[1], parts[2] + days);
  return '${result.year.toString().padLeft(4, '0')}-${result.month.toString().padLeft(2, '0')}-${result.day.toString().padLeft(2, '0')}';
}
