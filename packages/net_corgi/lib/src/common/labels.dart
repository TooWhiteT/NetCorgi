import 'package:material_ui/material_ui.dart';

/// 由面板选择语言，嵌入组件默认跟随宿主语言。
extension InspectorLabels on BuildContext {
  /// 根据当前语言在中文与英文之间选择。
  String nc(String chinese, String english) {
    final language =
        dependOnInheritedWidgetOfExactType<InspectorLanguage>()?.locale ??
        Localizations.maybeLocaleOf(this) ??
        View.of(this).platformDispatcher.locale;
    return language.languageCode == 'zh' ? chinese : english;
  }
}

/// 面板独立的语言选择，避免覆盖宿主的本地化委托。
final class InspectorLanguage extends InheritedWidget {
  /// 将明确的语言设置传给面板的所有子页面。
  const InspectorLanguage({
    super.key,
    required this.locale,
    required super.child,
  });

  /// 省略时由宿主决定语言。
  final Locale? locale;

  /// 仅在语言实际发生变化时重建标签。
  @override
  bool updateShouldNotify(InspectorLanguage oldWidget) =>
      locale != oldWidget.locale;
}
