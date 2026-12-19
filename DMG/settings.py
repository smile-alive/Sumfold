# dmgbuild 的配置，app 由 make dmg 传入，相对路径从仓库根目录算起。
import os

files = [defines["app"]]
symlinks = {"Applications": "/Applications"}

# 从 Paper 的「DMG 安装界面」页导出；dmgbuild 会自动合并同目录下的 background@2x.png。
background = "DMG/background.png"
# 高度是 384 的背景图加 32 的标题栏。用户开了路径栏和状态栏时底部会被盖住 56，
# 所以背景图最下面 56 只留空白。
window_rect = ((200, 200), (660, 416))
icon_size = 128
text_size = 13
# 图标中心，要和背景图里的 in 和箭头对齐。
icon_locations = {"Sumfold.app": (170, 164), "Applications": (490, 164)}


# 用户开了显示隐藏文件时，Finder 会列出 .background.tiff 并撑出滚动条，但始终不列出 ._ 开头的文件。
# 背景图的 alias 记录了文件 ID，改名后 Finder 仍能找到；这依赖默认的 HFS+，换格式要重新验证。
def create_hook(mount_point, options):
    os.rename(
        os.path.join(mount_point, ".background.tiff"),
        os.path.join(mount_point, "._background.tiff"),
    )
