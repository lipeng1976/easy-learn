import 'package:flutter/material.dart';

import '../domain/name_policy.dart';
import '../theme/pet_theme.dart';

/// §8.2 步 2 / §8.6.2 命名弹窗：预填官方建议名、2~8 字、敏感词过滤、历史不重复。
class NameDialog extends StatefulWidget {
  final String title;
  final String prefill;
  final List<String> previousNames;
  final ValueChanged<String> onSubmit;
  final NamePolicy policy;

  /// 预填的建议名（官方招名 / 当前招名）是运营给定的内容，可能含
  /// [NamePolicy] 最小词表里的字（例如第 2 招「毛毛球滚攻」的「滚」）。
  /// 置 true 时，用户**原样确认预填名**视为合法，不再被敏感词表拦下 ——
  /// 否则弹窗会停在原地、看起来像「点了没反应」。用户改成别的名字仍走
  /// 完整校验。
  final bool allowPrefill;

  /// 「先不改名」按下时除了关弹窗外还要做的事。
  ///
  /// 解锁流程必须传：不解锁就等于「点了没反应」；改名流程不传，关掉即可。
  final VoidCallback? onSkip;

  const NameDialog({
    super.key,
    required this.title,
    required this.prefill,
    required this.onSubmit,
    this.previousNames = const [],
    NamePolicy? policy,
    this.allowPrefill = false,
    this.onSkip,
  }) : policy = policy ?? const NamePolicy();

  @override
  State<NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<NameDialog> {
  late final TextEditingController _ctrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.prefill);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _confirm() {
    final name = _ctrl.text.trim();
    final String? err;
    if (widget.allowPrefill && name == widget.prefill.trim()) {
      err = null;
    } else {
      err = widget.policy.validate(name);
    }
    String? finalErr = err;
    if (finalErr == null && widget.previousNames.contains(name)) {
      finalErr = '这个名字用过啦，换一个试试吧～';
    }
    if (finalErr != null) {
      setState(() => _error = finalErr);
      return;
    }
    widget.onSubmit(name);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: PetTheme.cardWhite,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(PetRadius.dialog)),
        title: Text(widget.title,
            style: const TextStyle(
                fontSize: PetType.title, fontWeight: FontWeight.w700, color: PetTheme.textMain)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('给这招取个名字吧（2~8 字，不收费）',
                style: TextStyle(fontSize: PetType.label, color: PetTheme.textSub)),
            const SizedBox(height: 10),
            TextField(
              controller: _ctrl,
              maxLength: 8,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: InputDecoration(
                filled: true,
                fillColor: Colors.white,
                counterText: '',
                errorText: _error,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(PetRadius.field),
                  borderSide: BorderSide(color: PetTheme.accent.withValues(alpha: 0.4)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(PetRadius.field),
                  borderSide: BorderSide(color: PetTheme.accent.withValues(alpha: 0.4)),
                ),
                focusedBorder: const OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(PetRadius.field)),
                  borderSide: BorderSide(color: PetTheme.accent, width: 2),
                ),
              ),
              style: const TextStyle(fontSize: PetType.heading, color: PetTheme.textMain),
            ),
          ],
        ),
        actions: [
          SizedBox(
            height: PetTheme.minTapTarget,
            child: TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                widget.onSkip?.call();
              },
              child: const Text('先不改名', style: TextStyle(color: PetTheme.textSub)),
            ),
          ),
          SizedBox(
            height: PetTheme.minTapTarget,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: PetTheme.accent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(PetRadius.card)),
                elevation: 0,
              ),
              onPressed: _confirm,
              child: const Text('就叫这个',
                  style: TextStyle(fontSize: PetType.strong, fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      );
}
