import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:gym_automation/data/database.dart';
import 'package:gym_automation/data/repository.dart';

void main() {
  late GymDatabase db;
  late GymRepository repository;

  setUp(() {
    db = GymDatabase.forTesting(NativeDatabase.memory());
    repository = GymRepository(db);
  });

  tearDown(() async => db.close());

  test('creates a member and first membership atomically', () async {
    final id = await repository.addMemberWithMembership(
      name: 'Asha Rao', phone: '9876543210', joinDate: '2026-12-01',
      notes: 'Morning', createdAt: '2026-12-01T10:00:00',
      planName: 'Monthly', amountPaid: 1200, paymentMode: 'upi',
      startDate: '2026-12-01', endDate: '2026-12-31',
    );
    final history = await repository.membershipHistory(id);
    expect(history, hasLength(1));
    expect(history.single.planName, 'Monthly');
    expect(history.single.amountPaid, 1200);
    expect((await repository.exportRows()).single.member.phone, '9876543210');
  });

  test('renew twice and undo only the latest membership', () async {
    final id = await _member(repository);
    await repository.renew(memberId: id, planName: 'Quarterly', startDate: '2027-01-01',
      endDate: '2027-03-31', amount: 3000, mode: 'cash', createdAt: '2026-12-24T09:00:00');
    await repository.renew(memberId: id, planName: 'Annual', startDate: '2027-04-01',
      endDate: '2028-03-31', amount: 10000, mode: 'card', createdAt: '2027-03-30T09:00:00');
    expect((await repository.currentMembership(id))?.planName, 'Annual');
    expect(await repository.undoLastMembership(id), isTrue);
    expect((await repository.currentMembership(id))?.planName, 'Quarterly');
    expect(await repository.undoLastMembership(id), isTrue);
    expect((await repository.currentMembership(id))?.planName, 'Monthly');
  });

  test('watchMembers searches and filters by current end date', () async {
    await _member(repository, name: 'Expired Member', phone: '1111111111', end: '2026-12-23');
    await _member(repository, name: 'Today Member', phone: '2222222222', end: '2026-12-24');
    await _member(repository, name: 'Later Member', phone: '3333333333', end: '2027-01-20');
    final expired = await repository.watchMembers('', MemberFilter.expired, today: '2026-12-24').first;
    final expiring = await repository.watchMembers('', MemberFilter.expiring, today: '2026-12-24', windowDays: 3).first;
    final searched = await repository.watchMembers('later', MemberFilter.all, today: '2026-12-24').first;
    expect(expired.map((row) => row.member.name), ['Expired Member']);
    expect(expiring.map((row) => row.member.name), ['Today Member']);
    expect(searched.map((row) => row.member.name), ['Later Member']);
  });

  test('counts membership statuses and returns history and settings', () async {
    await _member(repository, end: '2026-12-23');
    await _member(repository, end: '2026-12-25');
    await _member(repository, end: '2027-01-20');
    final counts = await repository.watchCounts('2026-12-24', 3).first;
    expect(counts.active, 1);
    expect(counts.expiring, 1);
    expect(counts.expired, 1);
    expect(await repository.getSetting('expiry_window_days'), '3');
    expect(await repository.getSetting('notify_time'), '09:00');
    await repository.setSetting('notify_time', '08:30');
    expect(await repository.getSetting('notify_time'), '08:30');
  });

  test('member update, archive, and plan CRUD', () async {
    final id = await _member(repository);
    await repository.updateMember(id: id, name: 'Updated', phone: '9999999999', joinDate: '2026-12-01', notes: 'x');
    expect((await repository.getMember(id))?.name, 'Updated');
    final planId = await repository.createPlan(name: 'Six Month', durationMonths: 6, price: 5000);
    expect((await repository.getPlans()).single.name, 'Six Month');
    await repository.updatePlan(id: planId, name: 'Half Year', durationMonths: 6, price: 5100, isActive: true);
    expect((await repository.getPlans()).single.name, 'Half Year');
    await repository.archivePlan(planId);
    expect((await repository.getPlans()).single.isActive, false);
    await repository.archiveMember(id);
    expect((await repository.getMember(id))?.isArchived, true);
  });

  test('debug seeder inserts 300 members across the requested expiry range', () async {
    await repository.seedDebugData(today: '2026-12-24');
    final rows = await repository.watchMembers('', MemberFilter.all, today: '2026-12-24').first;
    expect(rows, hasLength(300));
    expect(rows.map((row) => row.currentEndDate).toSet(), containsAll([
      '2026-11-24', // 30 days before today
      '2026-12-24', // today
      '2027-02-22', // 60 days after today
    ]));
    expect((await repository.exportRows()).every((row) => row.history.length == 1), isTrue);
  });
}

Future<int> _member(GymRepository repository, {String name = 'Member', String phone = '9876543210', String end = '2026-12-31'}) =>
    repository.addMemberWithMembership(
      name: name, phone: phone, joinDate: '2026-12-01', notes: '', createdAt: '2026-12-01T09:00:00',
      planName: 'Monthly', amountPaid: 1200, paymentMode: 'cash', startDate: '2026-12-01', endDate: end,
    );
