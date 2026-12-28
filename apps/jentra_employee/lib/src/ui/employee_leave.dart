import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:jentra_design_system/jentra_design_system.dart';
import 'package:uuid/uuid.dart';

import '../data/employee_gateway.dart';
import '../data/employee_self_service.dart';
import '../data/employee_workplace_time.dart';
import '../employee_controller.dart';
import '../employee_self_service_controller.dart';
import '../l10n/employee_strings.dart';
import 'employee_components.dart';
import 'employee_service_common.dart';
import 'employee_surfaces.dart';

class EmployeeLeaveBody extends StatefulWidget {
  const EmployeeLeaveBody({
    required this.employee,
    required this.onDraft,
    super.key,
  });
  final EmployeeController employee;
  final VoidCallback onDraft;
  @override
  State<EmployeeLeaveBody> createState() => _EmployeeLeaveBodyState();
}

class _EmployeeLeaveBodyState extends State<EmployeeLeaveBody> {
  EmployeeSelfServiceController get c => widget.employee.selfService;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _reload();
        c.restorePending();
      }
    });
  }

  Future<void> _reload() async {
    await c.load(EmployeeService.leaveRequests);
    await c.load(EmployeeService.leavePolicies);
    await c.load(EmployeeService.leaveBatches);
  }

  Future<void> _request() async {
    final draft = widget.employee.leaveDraft;
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => EmployeeLeaveRequestScreen(controller: c, draft: draft),
      ),
    );
    if (!mounted) return;
    // Retain the exact draft after cancellation, failure or a lost response.
    if (sent == true &&
        draft != null &&
        identical(widget.employee.leaveDraft, draft)) {
      await widget.employee.discardLeaveDraft();
    }
    if (mounted) await _reload();
  }

  Future<void> _intent(EmployeeServiceRecord row) async {
    final s = EmployeeStrings.of(context);
    final reason = TextEditingController();
    final cancel = row.values['status'] == 'approved';
    final answer = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s(cancel ? 'leaveCancelRequest' : 'leaveWithdraw')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (cancel) Text(s('leaveCancelCopy')),
              TextField(
                controller: reason,
                maxLength: 1000,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(labelText: s('requestReason')),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(s('cancel')),
          ),
          FilledButton(
            onPressed: () {
              if (reason.text.trim().isNotEmpty) {
                Navigator.pop(context, reason.text.trim());
              }
            },
            child: Text(s('requestSend')),
          ),
        ],
      ),
    );
    reason.clear();
    reason.dispose();
    if (!mounted || answer == null) return;
    await c.submit('employee_self_leave_intent', {
      'p_request_id': row.id,
      'p_action': cancel ? 'cancel_request' : 'withdraw',
      'p_expected_version': row.version,
      'p_reason': answer,
    });
    if (mounted) await c.load(EmployeeService.leaveRequests);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      final s = EmployeeStrings.of(context);
      final policies =
          c.pages[EmployeeService.leavePolicies]?.items ??
          <EmployeeServiceRecord>[];
      final batches =
          c.pages[EmployeeService.leaveBatches]?.items ??
          <EmployeeServiceRecord>[];
      return EmployeePageBody(
        onRefresh: _reload,
        block: JentraBlock.teal,
        title: s('leaveHistory'),
        header: [
          const SizedBox(height: 8),
          Text(s('leaveApprovalCopy')),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('employee-submit-leave'),
            onPressed: c.actionBusy || c.pending != null || policies.isEmpty
                ? null
                : _request,
            icon: const Icon(Icons.event_available_outlined),
            label: Text(s('leaveSubmit')),
          ),
        ],
        children: [
          if (widget.employee.leaveDraft != null)
            EmployeeMessage(title: s('notSubmitted'), message: s('leaveCopy')),
          if (serviceFeedbackVisible(c)) EmployeeServiceFeedback(controller: c),
          if (serviceStateVisible(c, EmployeeService.leavePolicies))
            EmployeeServiceListState(
              controller: c,
              service: EmployeeService.leavePolicies,
            ),
          if (serviceMoreVisible(c, EmployeeService.leavePolicies))
            EmployeeServiceMore(
              controller: c,
              service: EmployeeService.leavePolicies,
            ),
          if (serviceStateVisible(c, EmployeeService.leaveRequests))
            EmployeeServiceListState(
              controller: c,
              service: EmployeeService.leaveRequests,
            ),
          for (final batch in batches) EmployeeLeaveBatchCard(batch: batch),
          for (final row in employeeUnbatchedLeave(
            c.pages[EmployeeService.leaveRequests]?.items ??
                <EmployeeServiceRecord>[],
            batches,
          ))
            EmployeeSurface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _LeaveSummary(row: row),
                  if (row.values['cancellation_request'] != null) ...[
                    const SizedBox(height: 12),
                    EmployeeStatus.record(
                      selfText(
                        selfMap(row.values['cancellation_request'])['status'],
                        max: 80,
                      ),
                      s,
                    ),
                    if (selfMap(
                          row.values['cancellation_request'],
                        )['resolution'] !=
                        null)
                      Text(
                        selfText(
                          selfMap(
                            selfMap(
                              row.values['cancellation_request'],
                            )['resolution'],
                          )['reason'],
                          max: 1000,
                        ),
                      ),
                  ],
                  if ({
                    'created',
                    'submitted',
                    'approved',
                  }.contains(row.values['status'])) ...[
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed:
                          c.actionBusy ||
                              c.pending != null ||
                              (row.values['cancellation_request'] is Map &&
                                  selfMap(
                                        row.values['cancellation_request'],
                                      )['status'] ==
                                      'cancellation_requested')
                          ? null
                          : () => _intent(row),
                      child: Text(
                        s(
                          row.values['status'] == 'approved'
                              ? 'leaveCancelRequest'
                              : 'leaveWithdraw',
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (serviceMoreVisible(c, EmployeeService.leaveRequests))
            EmployeeServiceMore(
              controller: c,
              service: EmployeeService.leaveRequests,
            ),
          EmployeeActionTile(
            title: s(
              widget.employee.leaveDraft == null ? 'createDraft' : 'editDraft',
            ),
            subtitle: s('notSubmitted'),
            block: JentraBlock.cyan,
            icon: Icons.edit_note_outlined,
            onTap: widget.onDraft,
          ),
          EmployeeInset(
            child: Text(
              s('draftExpires'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      );
    },
  );
}

/// The first and last day of a request as calendar tiles.
class _LeaveDays extends StatelessWidget {
  const _LeaveDays({required this.start, required this.end});
  final Object? start, end;
  @override
  Widget build(BuildContext context) {
    final language = EmployeeStrings.of(context).language;
    final first = DateTime.tryParse('$start');
    final last = DateTime.tryParse('$end');
    Widget tile(DateTime day) => JentraBlockDay(
      day: '${day.day}',
      month: DateFormat.MMM(language).format(day),
      block: JentraBlock.teal,
    );
    // The same dates are written out beside the tiles.
    return ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (first != null) tile(first),
          if (first != null &&
              last != null &&
              !DateUtils.isSameDay(first, last)) ...[
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: Text('–'),
            ),
            tile(last),
          ],
        ],
      ),
    );
  }
}

/// The days as tiles, with the facts beside them or under them for large text.
class _LeaveLayout extends StatelessWidget {
  const _LeaveLayout({
    required this.start,
    required this.end,
    required this.children,
  });
  final Object? start, end;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final days = _LeaveDays(start: start, end: end);
    final facts = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    if (context.jentraLargeText) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [days, facts],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 14,
      children: [
        days,
        Expanded(child: facts),
      ],
    );
  }
}

class _LeaveSummary extends StatelessWidget {
  const _LeaveSummary({required this.row});
  final EmployeeServiceRecord row;
  @override
  Widget build(BuildContext context) {
    final s = EmployeeStrings.of(context);
    final text = Theme.of(context).textTheme;
    final start = row.values['start_local'], end = row.values['end_local'];
    final reason = row.optionalText('reason', max: 1000);
    return _LeaveLayout(
      start: start,
      end: end,
      children: [
        Text(
          '${(row.integer('charge_seconds') / 3600).toStringAsFixed(2)} ${s('hoursUnit')}',
          style: text.titleLarge,
        ),
        const SizedBox(height: 2),
        Text(
          serviceSameDay(start, end)
              ? '${serviceDate(start, s, time: true)} – ${serviceTime(end, s)}'
              : '${serviceDate(start, s, time: true)} – ${serviceDate(end, s, time: true)}',
          style: text.bodySmall,
        ),
        const SizedBox(height: 6),
        EmployeeStatus.record(row.text('status', max: 80), s),
        if (reason != null) ...[const SizedBox(height: 6), Text(reason)],
      ],
    );
  }
}

class EmployeeLeaveRequestScreen extends StatefulWidget {
  const EmployeeLeaveRequestScreen({
    required this.controller,
    this.draft,
    super.key,
  });
  final EmployeeSelfServiceController controller;
  final EmployeeLeaveDraft? draft;
  @override
  State<EmployeeLeaveRequestScreen> createState() =>
      _EmployeeLeaveRequestScreenState();
}

class _EmployeeLeaveRequestScreenState
    extends State<EmployeeLeaveRequestScreen> {
  final _form = GlobalKey<FormState>();
  late final _reason = TextEditingController(text: widget.draft?.reason ?? '');
  late DateTime _start = widget.draft?.startDate ?? _initialStart();
  late DateTime _end = widget.draft == null
      ? DateTime(_start.year, _start.month, _start.day, 17)
      : DateTime(
          widget.draft!.endDate.year,
          widget.draft!.endDate.month,
          widget.draft!.endDate.day + 1,
        );
  String? _policyId;
  EmployeeFailure? _error;
  bool _balanceBusy = false;
  late bool _range = widget.draft != null;
  late DateTime _firstDay = DateTime(_start.year, _start.month, _start.day);
  late DateTime _lastDay = widget.draft?.endDate ?? _firstDay;
  EmployeeSelfServiceController get c => widget.controller;
  DateTime _initialStart() {
    final now = employeeWorkplaceTime(
      DateTime.now(),
      c.currentIdentity()?.workspace.timeZone ?? 'UTC',
    );
    return DateTime(now.year, now.month, now.day + 1, 9);
  }

  List<EmployeeServiceRecord> get policies =>
      c.pages[EmployeeService.leavePolicies]?.items ?? [];
  EmployeeServiceRecord? get policy {
    for (final value in policies) {
      if (value.id == _policyId) return value;
    }
    return null;
  }

  String get _asOf => employeeCivilDate(_range ? _firstDay : _start);
  @override
  void initState() {
    super.initState();
    _policyId = widget.draft == null ? policies.firstOrNull?.id : null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _balance();
    });
  }

  @override
  void dispose() {
    _reason.clear();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _balance() async {
    final id = _policyId;
    if (id == null) return;
    setState(() => _balanceBusy = true);
    await c.loadBalance(id, _asOf);
    if (mounted) setState(() => _balanceBusy = false);
  }

  Future<void> _date(bool start) async {
    final result = await pickEmployeeWallTime(context, start ? _start : _end);
    if (result == null || !mounted) return;
    setState(() {
      if (start) {
        _start = result;
      } else {
        _end = result;
      }
      _error = null;
    });
    await _balance();
  }

  Future<void> _day(bool first) async {
    final current = first ? _firstDay : _lastDay;
    final result = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(current.year - 1),
      lastDate: DateTime(current.year + 2),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (first) {
        _firstDay = result;
        if (_lastDay.isBefore(result)) _lastDay = result;
      } else {
        _lastDay = result;
      }
      _error = null;
    });
    await _balance();
  }

  Future<void> _submitRange() async {
    if (!_form.currentState!.validate() ||
        policy == null ||
        !employeeLeaveRangeValid(_firstDay, _lastDay)) {
      setState(
        () => _error = const EmployeeFailure(
          'VALIDATION_ERROR',
          'Check the date range.',
        ),
      );
      return;
    }
    try {
      final selected = policy!;
      setState(() => _balanceBusy = true);
      final balance = await c.loadBalance(selected.id, _asOf);
      if (!mounted || balance == null) return;
      final sent = await c.submit('employee_self_leave_range_submit', {
        'p_request_id': const Uuid().v4(),
        'p_expected_balance_version': balance.version,
        'p_payload': {
          'policy_version_id': selected.text('policy_version_id', max: 36),
          'calendar_version_id': selected.text('calendar_version_id', max: 36),
          'start_date': employeeCivilDate(_firstDay),
          'end_date': employeeCivilDate(_lastDay),
          'reason': _reason.text.trim(),
        },
      });
      if (mounted && sent) Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (mounted) setState(() => _error = employeeFailure(error));
    } finally {
      if (mounted) setState(() => _balanceBusy = false);
    }
  }

  Future<void> _submit() async {
    if (_range) return _submitRange();
    if (!_form.currentState!.validate() ||
        policy == null ||
        !_end.isAfter(_start) ||
        _end.difference(_start) > const Duration(days: 366)) {
      setState(
        () => _error = const EmployeeFailure(
          'VALIDATION_ERROR',
          'Check the date range.',
        ),
      );
      return;
    }
    try {
      final selected = policy!;
      final first = employeeWorkplaceInstant(
        _start,
        selected.text('timezone', max: 100),
      );
      final last = employeeWorkplaceInstant(
        _end,
        selected.text('timezone', max: 100),
      );
      // Obtain a current account version immediately before sealing the request.
      setState(() => _balanceBusy = true);
      final balance = await c.loadBalance(selected.id, _asOf);
      if (!mounted || balance == null) return;
      final sent = await c.submit('employee_self_leave_submit', {
        'p_request_id': const Uuid().v4(),
        'p_expected_balance_version': balance.version,
        'p_payload': {
          'policy_version_id': selected.text('policy_version_id', max: 36),
          'calendar_version_id': selected.text('calendar_version_id', max: 36),
          'start_local': first.local,
          'end_local': last.local,
          'start_offset_seconds': first.offsetSeconds,
          'end_offset_seconds': last.offsetSeconds,
          'reason': _reason.text.trim(),
        },
      });
      if (mounted && sent) Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (mounted) setState(() => _error = employeeFailure(error));
    } finally {
      if (mounted) setState(() => _balanceBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      final s = EmployeeStrings.of(context);
      final selected = policy;
      final balance = c.balances[_policyId];
      return Scaffold(
        appBar: jentraBlockAppBar(
          context,
          block: JentraBlock.teal,
          title: Text(s('leaveSubmit')),
        ),
        body: EmployeePageBody(
          block: JentraBlock.teal,
          header: [Text(s('leaveApprovalCopy'))],
          children: [
            if (widget.draft != null)
              EmployeeMessage(
                title: s('notSubmitted'),
                message: s('leaveCopy'),
              ),
            if (serviceFeedbackVisible(c))
              EmployeeServiceFeedback(controller: c),
            if (_error != null)
              EmployeeMessage(
                title: employeeServiceFailure(_error!, s),
                error: true,
              ),
            EmployeeSurface(
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: _policyId,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: s('leavePolicy')),
                      items: [
                        for (final value in policies)
                          DropdownMenuItem(
                            value: value.id,
                            child: Text(value.text('name', max: 160)),
                          ),
                      ],
                      onChanged: c.actionBusy || _balanceBusy
                          ? null
                          : (value) {
                              setState(() => _policyId = value);
                              _balance();
                            },
                      validator: (value) =>
                          value == null ? s('requestInvalid') : null,
                    ),
                    const SizedBox(height: 16),
                    if (selected != null)
                      Text(
                        '${s('requestZone')}: ${selected.text('timezone', max: 100)}',
                      ),
                    if (_balanceBusy) const LinearProgressIndicator(),
                    if (balance != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        '${s('leaveBalance')}: ${(balance.availableSeconds / 3600).toStringAsFixed(2)} ${s('hoursUnit')}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        '${s('leaveReserved')}: ${(balance.reservedSeconds / 3600).toStringAsFixed(2)} ${s('hoursUnit')}',
                      ),
                    ],
                    const SizedBox(height: 16),
                    SwitchListTile(
                      key: const Key('employee-leave-range'),
                      contentPadding: EdgeInsets.zero,
                      title: Text(s('leaveRangeToggle')),
                      subtitle: Text(s('leaveRangeCopy')),
                      value: _range,
                      onChanged: c.actionBusy || _balanceBusy
                          ? null
                          : (value) {
                              setState(() {
                                _range = value;
                                _error = null;
                              });
                              _balance();
                            },
                    ),
                    const SizedBox(height: 12),
                    if (_range) ...[
                      OutlinedButton(
                        key: const Key('employee-leave-first-day'),
                        onPressed: c.actionBusy || _balanceBusy
                            ? null
                            : () => _day(true),
                        child: Text(
                          '${s('leaveRangeFirst')}: ${serviceDate(employeeCivilDate(_firstDay), s)}',
                        ),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        key: const Key('employee-leave-last-day'),
                        onPressed: c.actionBusy || _balanceBusy
                            ? null
                            : () => _day(false),
                        child: Text(
                          '${s('leaveRangeLast')}: ${serviceDate(employeeCivilDate(_lastDay), s)}',
                        ),
                      ),
                      if (!employeeLeaveRangeValid(_firstDay, _lastDay))
                        Text(s('leaveRangeInvalid')),
                    ] else ...[
                      OutlinedButton(
                        onPressed: c.actionBusy || _balanceBusy
                            ? null
                            : () => _date(true),
                        child: Text(
                          '${s('requestStart')}: ${serviceDate(_start.toIso8601String(), s, time: true)}',
                        ),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: c.actionBusy || _balanceBusy
                            ? null
                            : () => _date(false),
                        child: Text(
                          '${s('requestEnd')}: ${serviceDate(_end.toIso8601String(), s, time: true)}',
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _reason,
                      enabled: !c.actionBusy && !_balanceBusy,
                      minLines: 3,
                      maxLines: 6,
                      maxLength: 1000,
                      decoration: InputDecoration(
                        labelText: s('requestReason'),
                      ),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? s('requestInvalid')
                          : null,
                    ),
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed:
                          c.actionBusy ||
                              _balanceBusy ||
                              c.pending != null ||
                              selected == null
                          ? null
                          : _submit,
                      child: Text(s('requestSend')),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// A YYYY-MM-DD civil date for the server; never converted through UTC.
String employeeCivilDate(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

/// A day of a multi-day request is shown inside its batch, not alone.
List<EmployeeServiceRecord> employeeUnbatchedLeave(
  List<EmployeeServiceRecord> requests,
  List<EmployeeServiceRecord> batches,
) {
  final batched = {
    for (final batch in batches)
      for (final day in batch.values['days']! as List)
        selfMap(day)['request_id'],
  };
  return [
    for (final row in requests)
      if (!batched.contains(row.id)) row,
  ];
}

/// A range covers at most 31 calendar days, first and last included.
bool employeeLeaveRangeValid(DateTime first, DateTime last) {
  final days = DateTime.utc(
    last.year,
    last.month,
    last.day,
  ).difference(DateTime.utc(first.year, first.month, first.day)).inDays;
  return days >= 0 && days < 31;
}

/// A multi-day request as one item: its status, dates and each working day.
class EmployeeLeaveBatchCard extends StatelessWidget {
  const EmployeeLeaveBatchCard({required this.batch, super.key});
  final EmployeeServiceRecord batch;
  @override
  Widget build(BuildContext context) {
    final s = EmployeeStrings.of(context);
    final days = [
      for (final day in batch.values['days']! as List) selfMap(day),
    ];
    return EmployeeSurface(
      key: Key('employee-leave-batch-${batch.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _LeaveLayout(
            start: batch.values['start_date'],
            end: batch.values['end_date'],
            children: [
              Text(
                '${days.length} ${s('leaveRangeDays')} · ${(batch.integer('charge_seconds') / 3600).toStringAsFixed(2)} ${s('hoursUnit')}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 2),
              Text(
                '${serviceDate(batch.values['start_date'], s)} – ${serviceDate(batch.values['end_date'], s)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 6),
              EmployeeStatus.record(batch.text('status', max: 80), s),
            ],
          ),
          const SizedBox(height: 10),
          for (final day in days)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                '${serviceDate(day['leave_date'], s)} · ${s(selfText(day['status'], max: 80))}',
              ),
            ),
        ],
      ),
    );
  }
}
