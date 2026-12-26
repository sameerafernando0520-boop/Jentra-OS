import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:jentra_design_system/jentra_design_system.dart';

import '../data/employee_gateway.dart';
import '../l10n/employee_strings.dart';

class EmployeeAvatar extends StatefulWidget {
  const EmployeeAvatar({
    required this.name,
    this.photo,
    this.size = 64,
    this.accent = false,
    super.key,
  });
  final String name;
  final Uint8List? photo;
  final double size;

  /// Lime initials, for an avatar that stands on a lime block.
  final bool accent;
  @override
  State<EmployeeAvatar> createState() => _EmployeeAvatarState();
}

class _EmployeeAvatarState extends State<EmployeeAvatar> {
  void _evict(Uint8List? bytes) {
    if (bytes != null) unawaited(MemoryImage(bytes).evict().then<void>((_) {}));
  }

  @override
  void didUpdateWidget(EmployeeAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.photo, widget.photo)) _evict(oldWidget.photo);
  }

  @override
  void dispose() {
    // Do not retain private photo pixels in Flutter's shared image cache after
    // account masking, replacement or removal. Evict only this owned provider.
    _evict(widget.photo);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.name;
    final photo = widget.photo;
    final size = widget.size;
    final words = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final initials = words.isEmpty
        ? '?'
        : [
            words.first,
            if (words.length > 1) words.last,
          ].map((w) => w.characters.first).join().toUpperCase();
    return Semantics(
      image: true,
      label: EmployeeStrings.of(context)('profilePhoto'),
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: size,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(size * .32),
            child: photo != null
                ? Image.memory(
                    photo,
                    key: const Key('employee-avatar-image'),
                    fit: BoxFit.cover,
                    gaplessPlayback: false,
                    errorBuilder: (_, _, _) => _initials(initials),
                  )
                : _initials(initials),
          ),
        ),
      ),
    );
  }

  Widget _initials(String initials) => ColoredBox(
    color: context.jentraBlocks.fill(JentraBlock.navy),
    child: Center(
      child: Text(
        initials,
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontFamily: JentraTypography.sansFamily,
          fontFamilyFallback: JentraTypography.fallbackFamilies,
          color: widget.accent ? JentraBlockColors.lime : Colors.white,
          fontSize: widget.size * .38,
          letterSpacing: -.5,
          fontWeight: FontWeight.w800,
        ),
      ),
    ),
  );
}

/// Who is signed in, at the top of Home. Opens the profile.
class EmployeeIdentityHero extends StatelessWidget {
  const EmployeeIdentityHero({
    required this.identity,
    required this.onOpen,
    this.photo,
    super.key,
  });
  final EmployeeIdentity identity;
  final Uint8List? photo;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      key: const Key('employee-open-profile'),
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            EmployeeAvatar(name: identity.displayName, photo: photo, size: 54),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    identity.displayName,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  Text(
                    '${identity.workspace.branchName}, ${identity.workspace.tenantName}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right_rounded, size: 24),
          ],
        ),
      ),
    ),
  );
}
