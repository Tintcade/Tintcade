import 'package:material_ui/material_ui.dart';

import '../../css.dart';
import '../../notifications.dart';
import '../../platform.dart' show errorText;
import '../../tokens.dart';
import '../../widgets.dart';

/// Asks Steam for something and shows it, or why there is nothing.
class SteamLoader<T> extends StatefulWidget {
  const SteamLoader({
    super.key,
    required this.load,
    required this.builder,
    this.loading,
  });

  /// Shown until there is something.
  final Widget? loading;

  final Future<T> Function() load;
  final Widget Function(BuildContext context, T value, VoidCallback again)
      builder;

  @override
  State<SteamLoader<T>> createState() => _SteamLoaderState<T>();
}

class _SteamLoaderState<T> extends State<SteamLoader<T>> {
  T? _value;
  bool _loaded = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final value = await widget.load();
      if (!mounted) return;
      setState(() {
        _value = value;
        _loaded = true;
        _error = '';
      });
    } catch (error) {
      if (mounted) setState(() => _error = errorText(error));
    }
  }

  void _again() {
    setState(() => _error = '');
    _load();
  }

  @override
  Widget build(BuildContext context) => _error.isNotEmpty
      ? Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              SteamHint(_error),
              CssButton(
                label: 'Try again',
                kind: CssButtonKind.tonal,
                onTap: _again,
              ),
            ],
          ),
        )
      : !_loaded
          ? widget.loading ??
              Align(
                alignment: Alignment.topCenter,
                child: SingleChildScrollView(
                  physics: const NeverScrollableScrollPhysics(),
                  child: Skeleton.rows(5),
                ),
              )
          : widget.builder(context, _value as T, _load);
}

class SteamHint extends StatelessWidget {
  const SteamHint(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => CssText(
        text,
        textAlign: TextAlign.center,
        style: gs(15, lineHeight: 1.5, color: C.onSurfaceVariant),
      );
}

/// Runs [change] and tells when Steam refuses. True when it worked.
Future<bool> steamChange(String title, Future<void> Function() change) async {
  try {
    await change();
    return true;
  } catch (error) {
    notifications.notify(title: title, body: errorText(error), icon: 'error');
    return false;
  }
}
