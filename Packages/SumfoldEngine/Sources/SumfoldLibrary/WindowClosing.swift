/// 关窗口后要不要退出。放在包里是为了能测试；认出关的是哪个窗口由 app 负责。
public enum WindowClosing {
    /// 菜单栏图标关着时主窗口是唯一的入口，关掉它就退出；图标开着时留在菜单栏，从图标重新打开。
    /// 关设置窗口从不退出，即使它是最后一个窗口。
    public static func quitsApp(closingMainWindow: Bool, showsStatusItem: Bool) -> Bool {
        closingMainWindow && !showsStatusItem
    }
}
