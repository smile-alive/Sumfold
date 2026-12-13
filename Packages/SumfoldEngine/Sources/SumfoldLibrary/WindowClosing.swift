public enum WindowClosing {
    /// 即使设置窗口最后关闭，也不触发退出。
    public static func quitsApp(closingMainWindow: Bool, showsStatusItem: Bool) -> Bool {
        closingMainWindow && !showsStatusItem
    }
}
