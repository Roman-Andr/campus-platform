import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/account_restriction.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/widgets/api_error_view.dart';
import '../application/appeals.dart';
import 'appeal_labels.dart';
import 'appeal_status.dart';

class AppealsScreen extends ConsumerStatefulWidget {
  const AppealsScreen({required this.filter, super.key});

  final AppealSources filter;

  @override
  ConsumerState<AppealsScreen> createState() => _AppealsScreenState();
}

class _AppealsScreenState extends ConsumerState<AppealsScreen> {
  final _cursors = <String?>[null];

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final time = appealCityTime(context, ref);
    final provider = appealSourcesProvider((
      filter: widget.filter,
      cursor: _cursors.last,
    ));
    return _AppealScaffold(
      title: l.appealsTitle,
      refresh: () async {
        if (_cursors.length > 1) {
          setState(() => _cursors.removeRange(1, _cursors.length));
        }
        final first = appealSourcesProvider((
          filter: widget.filter,
          cursor: null,
        ));
        await _waitFor(ref.refresh(first.future));
      },
      children: [
        _AppealResult(
          value: ref.watch(provider),
          onRetry: () => ref.invalidate(provider),
          content: (page) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: CampusSpace.sm,
            children: [
              if (page.items.isEmpty)
                if (widget.filter.target == null)
                  StatePanel(
                    title: l.appealsTitle,
                    description: l.appealsEmpty,
                    icon: Icons.gavel_outlined,
                  )
                else
                  AppealUnavailableNotice(message: l.appealUnavailable),
              for (final source in page.items)
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    title: Text(appealSourceTitle(l, source)),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: CampusSpace.xs,
                      children: [
                        Text(time(source.occurredAt)),
                        if (source.hasAppeal)
                          StatusLabel(
                            data: StatusViewData(label: l.appealAlreadyFiled),
                          ),
                      ],
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push(
                      AppRoutes.appealsDecisionOf(source.decisionId),
                    ),
                  ),
                ),
              if (_cursors.length > 1 || page.nextPage != null)
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    if (_cursors.length > 1)
                      TextButton(
                        onPressed: () => setState(_cursors.removeLast),
                        child: Text(l.complaintsPrevious),
                      ),
                    if (page.nextPage case final cursor?)
                      TextButton(
                        onPressed: () => setState(() => _cursors.add(cursor)),
                        child: Text(l.complaintsNext),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class AppealSourceScreen extends ConsumerWidget {
  const AppealSourceScreen({required this.id, super.key});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final provider = appealSourceProvider(id);
    final result = ref.watch(provider);
    final time = appealCityTime(context, ref);
    return _AppealScaffold(
      title: l.appealOriginalDecision,
      refresh: () => _waitFor(ref.refresh(provider.future)),
      children: [
        _AppealResult(
          value: result,
          onRetry: () => ref.invalidate(provider),
          content: (source) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: CampusSpace.md,
            children: [
              FormSection(
                title: appealSourceTitle(l, source),
                child: Text(time(source.occurredAt)),
              ),
              FormSection(
                title: l.appealOriginalReason,
                child: Text(appealSourceReason(context, ref, source)),
              ),
              if (source.target == AppealTarget.accountBlock)
                FormSection(
                  title: l.accountBlockEnd,
                  child: Text(switch (source.blockEndsAt) {
                    final at? => time(at),
                    null => l.accountBlockIndefinite,
                  }),
                ),
              if (source.myAppealId case final id?)
                FilledButton.tonal(
                  onPressed: () => context.push(AppRoutes.appealOf(id)),
                  child: Text(l.appealView),
                )
              else if (source.hasAppeal)
                AppealUnavailableNotice(message: l.appealAlreadyFiled)
              else
                _AppealForm(key: ValueKey(id), decisionId: id),
            ],
          ),
        ),
      ],
    );
  }
}

class _AppealForm extends ConsumerStatefulWidget {
  const _AppealForm({required this.decisionId, super.key});

  final String decisionId;

  @override
  ConsumerState<_AppealForm> createState() => _AppealFormState();
}

class _AppealFormState extends ConsumerState<_AppealForm> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  final _cancel = CancelToken();
  late final _submission = AppealSubmission(
    ref.read(campusApiProvider).appeals,
  );
  bool _sending = false;
  bool _filed = false;
  Object? _error;

  @override
  void dispose() {
    _cancel.cancel();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending || _filed || !_form.currentState!.validate()) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final appeal = await _submission.send(
        AppealInput(decisionId: widget.decisionId, reason: _reason.text.trim()),
        cancelToken: _cancel,
      );
      if (!mounted) return;
      _filed = true;
      ref.invalidate(appealSourcesProvider);
      ref.invalidate(appealSourceProvider(widget.decisionId));
      unawaited(context.push<void>(AppRoutes.appealOf(appeal.id)));
    } on Object catch (error) {
      if (!mounted) return;
      final failure = ApiFailure.from(error);
      if (failure case ProblemFailure(code: ProblemCode.appealExists)) {
        ref.invalidate(appealSourcesProvider);
        await _waitFor(
          ref.refresh(appealSourceProvider(widget.decisionId).future),
        );
      }
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final failure = _error == null ? null : ApiFailure.from(_error!);
    final unavailable = switch (failure) {
      ProblemFailure(status: 403 || 404) ||
      ProblemFailure(code: ProblemCode.appealExists) => true,
      _ => false,
    };
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: CampusSpace.md,
        children: [
          if (!unavailable) ...[
            InlineNotice(message: l.appealOnce, liveRegion: false),
            FormSection(
              title: l.appealTitle,
              child: TextFormField(
                controller: _reason,
                enabled: !_sending && !_filed,
                decoration: InputDecoration(labelText: l.appealYourReason),
                minLines: 3,
                maxLines: 6,
                validator: (value) => (value ?? '').trim().isEmpty
                    ? l.appealReasonRequired
                    : null,
              ),
            ),
            BusyAction(
              label: l.appealSubmit,
              busy: _sending,
              onPressed: _filed ? null : _send,
            ),
          ],
          if (_error case final error?)
            if (unavailable)
              AppealUnavailableNotice(message: appealFailureMessage(l, error))
            else
              InlineNotice(
                message: appealFailureMessage(l, error),
                tone: NoticeTone.error,
              ),
        ],
      ),
    );
  }
}

class AppealScreen extends ConsumerWidget {
  const AppealScreen({required this.id, super.key});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final provider = myAppealProvider(id);
    final time = appealCityTime(context, ref);
    return _AppealScaffold(
      title: l.appealTitle,
      refresh: () => _waitFor(ref.refresh(provider.future)),
      children: [
        _AppealResult(
          value: ref.watch(provider),
          onRetry: () => ref.invalidate(provider),
          content: (appeal) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: CampusSpace.md,
            children: [
              AppealStatusCard(
                title: appealTargetLabel(l, appeal.target),
                outcome: appeal.outcome.toJson() as String?,
                filed: l.appealFiledAt(time(appeal.createdAt)),
                reviewDeadline:
                    appeal.decidedAt == null && appeal.deadlineAt != null
                    ? time(appeal.deadlineAt!)
                    : null,
                overdue: appeal.overdue,
              ),
              FormSection(
                title: l.appealYourReason,
                child: Text(appeal.reason),
              ),
              if (appeal.decidedAt case final decided?)
                FormSection(
                  title: l.appealFinalReason,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: CampusSpace.sm,
                    children: [
                      Text(appeal.decisionReason ?? l.appealReasonUnavailable),
                      Text(l.appealDecidedAt(time(decided))),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AppealScaffold extends ConsumerWidget {
  const _AppealScaffold({
    required this.title,
    required this.refresh,
    required this.children,
  });

  final String title;
  final Future<void> Function() refresh;
  final List<Widget> children;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final blocked = ref.watch(accountRestrictionProvider) != null;
    return FlowScaffold(
      title: title,
      titleInAppBar: true,
      contentPadding: CampusSpace.page,
      onRefresh: refresh,
      leading: BackButton(
        onPressed: () {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go(blocked ? AppRoutes.accountBlocked : AppRoutes.home);
          }
        },
      ),
      appBarActions: [
        IconButton(
          onPressed: refresh,
          icon: const Icon(Icons.refresh),
          tooltip: l.noShowRefresh,
        ),
      ],
      children: children,
    );
  }
}

class _AppealResult<T> extends StatelessWidget {
  const _AppealResult({
    required this.value,
    required this.onRetry,
    required this.content,
  });

  final AsyncValue<T> value;
  final VoidCallback onRetry;
  final Widget Function(T) content;

  @override
  Widget build(BuildContext context) {
    if (value.hasError) {
      return ApiErrorView(
        error: value.error!,
        onRetry: onRetry,
        message: appealFailureMessage,
      );
    }
    return switch (value.value) {
      final data? => content(data),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }
}

Future<void> _waitFor(Future<Object?> request) async {
  try {
    await request;
  } on Object {
    // The provider displays the error and offers a retry.
  }
}
