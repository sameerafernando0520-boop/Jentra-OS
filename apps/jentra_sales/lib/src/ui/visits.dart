import 'package:flutter/material.dart';
import 'package:jentra_design_system/jentra_design_system.dart';

import '../models.dart';
import '../sales_controller.dart';
import 'components.dart';
import 'customers.dart';
import 'order_editor.dart';

class SalesVisits extends StatelessWidget {
  const SalesVisits(this.c, {super.key});
  final SalesController c;
  @override
  Widget build(BuildContext context) => SalesPageBody(
    block: JentraBlock.teal,
    title: 'Make every visit count.',
    subtitle: 'Plan the conversation. Capture the next step.',
    action: FilledButton.icon(
      onPressed: () => planVisit(context, c),
      icon: const Icon(Icons.add),
      label: const Text('Plan a visit'),
    ),
    children: [
      const SalesNotice(
        'Preview visit plan · Notes and visit outcomes stay in this session. No location is recorded and no customer is contacted.',
      ),
      SectionTitle('Your agenda · ${c.visits.length} visits', inPanel: false),
      for (final visit in c.visits) VisitRow(c, visit),
      if (c.visits.isEmpty)
        const SalesEmpty(
          'Your agenda is clear',
          'Plan a visit with a customer to get started.',
        ),
    ],
  );
}

class VisitRow extends StatelessWidget {
  const VisitRow(this.c, this.visit, {super.key});
  final SalesController c;
  final SalesVisit visit;
  @override
  Widget build(BuildContext context) {
    final customer = c.customer(visit.customerId);
    final done = visit.state == 'Completed';
    final text = Theme.of(context).textTheme;
    final time = Container(
      constraints: const BoxConstraints(minWidth: 68, minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: done
            ? context.jentraColors.neutralSurface
            : context.jentraBlocks.fill(JentraBlock.teal),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        visit.time,
        textScaler: context.jentraHeadingScaler,
        style: text.titleMedium?.copyWith(
          color: done ? context.jentraColors.textPrimary : Colors.white,
          fontWeight: FontWeight.w800,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
    return SalesPanel(
      padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
      onTap: () => openVisit(context, c, visit),
      child: Row(
        children: [
          IntrinsicWidth(child: time),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(customer.name, style: text.titleMedium),
                Text(
                  '${visit.purpose} · ${customer.area}',
                  style: text.bodySmall,
                ),
                if (done) ...[
                  const SizedBox(height: 4),
                  const StatusPill('Completed'),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          const Icon(Icons.chevron_right_rounded, size: 24),
        ],
      ),
    );
  }
}

Future<void> openVisit(
  BuildContext context,
  SalesController c,
  SalesVisit visit,
) => salesDialog<void>(context, _VisitDetail(c, visit));

class _VisitDetail extends StatefulWidget {
  const _VisitDetail(this.c, this.visit);
  final SalesController c;
  final SalesVisit visit;
  @override
  State<_VisitDetail> createState() => _VisitDetailState();
}

class _VisitDetailState extends State<_VisitDetail> {
  late final _note = TextEditingController(text: widget.visit.note);
  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c, visit = widget.visit;
    final customer = c.customer(visit.customerId);
    return SalesSheet(
      block: JentraBlock.teal,
      title: 'Visit details',
      closeLabel: 'Close visit',
      onClose: () => Navigator.pop(context),
      header: [
        Builder(
          builder: (context) => Text(
            visit.time,
            textScaler: context.jentraHeadingScaler,
            style: Theme.of(context).textTheme.displayLarge,
          ),
        ),
        Builder(
          builder: (context) => Text(
            customer.name,
            textScaler: context.jentraHeadingScaler,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
        ),
        const SizedBox(height: 2),
        Text(customer.area),
        const SizedBox(height: 10),
        StatusPill(visit.state),
      ],
      footer: SalesActions([
        OutlinedButton.icon(
          onPressed: () => openOrderEditor(context, c, customer: customer),
          icon: const Icon(Icons.add),
          label: const Text('New order'),
        ),
        FilledButton.icon(
          onPressed: () {
            c.recordPreviewVisit(visit, _note.text.trim());
            Navigator.pop(context);
            salesToast(context, 'Preview visit completed for this session.');
          },
          icon: const Icon(Icons.check),
          label: const Text('Complete preview visit'),
        ),
      ]),
      children: [
        SalesPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('Purpose'),
              Text(visit.purpose),
              const SizedBox(height: 12),
              Text(customer.address),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: () => openCustomer(context, c, customer),
                icon: const Icon(Icons.person_outline),
                label: const Text('Customer details'),
              ),
            ],
          ),
        ),
        SalesPanel(
          child: TextField(
            controller: _note,
            minLines: 3,
            maxLines: 6,
            maxLength: 1000,
            decoration: const InputDecoration(
              labelText: 'Visit notes & next steps',
              hintText: 'What did you discuss? What happens next?',
            ),
          ),
        ),
        const SalesNotice(
          'Preview notes are session-only. No GPS, customer message or business posting is recorded.',
        ),
      ],
    );
  }
}

Future<void> planVisit(BuildContext context, SalesController c) =>
    salesDialog<void>(context, _PlanVisit(c));

class _PlanVisit extends StatefulWidget {
  const _PlanVisit(this.c);
  final SalesController c;
  @override
  State<_PlanVisit> createState() => _PlanVisitState();
}

class _PlanVisitState extends State<_PlanVisit> {
  final _form = GlobalKey<FormState>();
  final _purpose = TextEditingController();
  String? _customer;
  TimeOfDay _time = const TimeOfDay(hour: 15, minute: 0);
  @override
  void dispose() {
    _purpose.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SalesSheet(
    block: JentraBlock.teal,
    title: 'Plan a preview visit',
    closeLabel: 'Close visit planner',
    onClose: () => Navigator.pop(context),
    footer: SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          widget.c.addPreviewVisit(
            SalesVisit(
              id: widget.c.newId(),
              customerId: _customer!,
              time:
                  '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}',
              purpose: _purpose.text.trim(),
              state: 'Scheduled',
            ),
          );
          Navigator.pop(context);
        },
        icon: const Icon(Icons.check),
        label: const Text('Add preview visit'),
      ),
    ),
    children: [
      SalesPanel(
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _customer,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Customer'),
                items: widget.c.customers
                    .map(
                      (c) => DropdownMenuItem(
                        value: c.id,
                        child: Text(c.name, overflow: TextOverflow.ellipsis),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() => _customer = v),
                validator: (v) => v == null ? 'Select a customer.' : null,
              ),
              const SizedBox(height: 24),
              TextFormField(
                controller: _purpose,
                maxLength: 240,
                decoration: const InputDecoration(
                  labelText: 'Purpose of visit',
                ),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'Add a purpose.' : null,
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () async {
                  final t = await showTimePicker(
                    context: context,
                    initialTime: _time,
                  );
                  if (t != null && mounted) setState(() => _time = t);
                },
                icon: const Icon(Icons.schedule),
                label: Text('Today at ${_time.format(context)}'),
              ),
            ],
          ),
        ),
      ),
      const SalesNotice(
        'This preview plan stays in the current session. No customer notification or location tracking is activated.',
      ),
    ],
  );
}
