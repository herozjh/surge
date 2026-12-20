# 生成 Prefs/Resources/*.plist（首页 + 各模块子页）
import plistlib
D='com.hark.keykit'   # 通知由设置页写完镜像后自己发（KKCommit），cell 不带 PostNotification
items=[]
def page(): 
    global items; items=[]
def save(name,title):
    import os
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)),f'Prefs/Resources/{name}.plist'),'wb') as fp: plistlib.dump({'items':items,'title':title},fp)
    print(name,len(items))
def g(label=None,footer=None):
    d={'cell':'PSGroupCell'}
    if label: d['label']=label
    if footer: d['footerText']=footer
    items.append(d)
def sw(k,l,d,sym,col,refresh=False):
    x={'cell':'PSSwitchCell','key':k,'label':l,'default':d,'defaults':D,'kkSymbol':sym,'kkColor':col}
    if refresh: x['kkRefresh']=True
    items.append(x)
def lst(k,l,titles,values,d,sym,col): items.append({'cell':'PSLinkListCell','detail':'KKListItemsController','key':k,'label':l,'default':d,'validTitles':titles,'validValues':values,'defaults':D,'kkSymbol':sym,'kkColor':col})
def seg(k,titles,values,d): items.append({'cell':'PSSegmentCell','key':k,'default':d,'validTitles':titles,'validValues':values,'defaults':D})
def label(l,sym,col): items.append({'cell':'PSStaticTextCell','label':l,'kkSymbol':sym,'kkColor':col})
def txt(k,l,d='',ph='',secure=False):
    x={'cell':'PSEditTextCell','key':k,'label':l,'default':d,'placeholder':ph,'defaults':D,'noAutoCorrect':True,'autoCaps':'None'}
    if secure: x['isSecure']=True
    items.append(x)
def sld(k,l,mn,mx,d,sym=None,col=None):
    x={'cell':'PSStaticTextCell','label':l}
    if sym: x['kkSymbol']=sym; x['kkColor']=col
    items.append(x)
    items.append({'cell':'PSSliderCell','key':k,'min':mn,'max':mx,'default':d,'showValue':True,'defaults':D})
def nav(l,a,sym,col): items.append({'cell':'PSButtonCell','label':l,'action':a,'kkNav':True,'kkSymbol':sym,'kkColor':col})
def module(l,a,key,sym,col): items.append({'cell':'PSButtonCell','label':l,'action':a,'kkModule':key,'kkSymbol':sym,'kkColor':col})
def btn(l,a,sym,col,danger=False):
    x={'cell':'PSButtonCell','label':l,'action':a,'kkSymbol':sym,'kkColor':col}
    if danger: x['kkDanger']=True
    items.append(x)
def color(l,k): items.append({'cell':'PSButtonCell','label':l,'action':'pickColor:','kkColorKey':k})
def backup(name, extra_footer=''):
    g('备份',f'导出会把{name}存成一个文件，可保存到“文件”或分享。导入会替换当前配置，原配置会自动备份一份。'+extra_footer)
    btn('导出配置','exportConfig','square.and.arrow.up','3478F6')
    btn('导入配置','importConfig','square.and.arrow.down','3478F6')
    g(None,f'清除{name}已保存的设置，其他模块不受影响。')
    btn('恢复默认设置','resetConfig','arrow.counterclockwise','FF3B30',True)

# ---------------- 首页 ----------------
page()
g('模块','按键盘从上到下排列：顶栏、按键、底栏。')
module('顶栏','openToolbar','ToolbarEnabled','menubar.rectangle','7B5CFA')
module('滑键','openSwipe','SwipeEnabled','hand.draw.fill','3478F6')
module('底栏','openDock','DockEnabled','dock.rectangle','20B486')
g('外观','iOS 26 风格（默认开）：按 iOS 26 真机键盘——全宽、顶部 32pt 大圆角、浅灰毛玻璃底，所有按键（含功能键、空格）白色、圆角 8.5pt，回车可用时为蓝色，无按键阴影。功能键颜色：可改回旧的灰色功能键。毛玻璃底：键盘底透出后面的内容（降低透明度 / 安全模式时自动不透明）。主题：6 款图片主题或自定义背景图，按键变成玻璃质感；背景图不透明度 / 模糊对图片主题都有效。修改后立即生效；个别 App 没刷新，收起键盘再打开即可。')
sw('Style26','iOS 26 风格',True,'keyboard.fill','007AFF')
lst('FuncKeyColor','功能键颜色',['与字母键相同（iOS 26）','灰色'],[0,1],0,'square.grid.3x2','8E8E93')
sw('Style26Blur','毛玻璃底',True,'drop.fill','32ADE6')
sw('Glass','玻璃质感',True,'sparkles','32ADE6')
sw('GlassTopRound','顶部圆角',False,'rectangle.roundedtop','32ADE6')
sw('KeyRound','键盘圆角',True,'keyboard','5E5CE6')
sw('GlassMenu','玻璃菜单',True,'text.bubble','32ADE6')
sw('TextureKeys','质感按键',False,'square.on.square','FF9500')
nav('主题','openThemes','photo.on.rectangle.angled','FF375F')
sld('BgOpacity','背景图不透明度',30,100,100,'circle.lefthalf.filled','FF375F')
sld('BgBlur','背景图模糊',0,30,0,'aqi.medium','FF375F')
nav('键盘配色','openColors','paintpalette.fill','FF9500')
g('通用','安全模式：不接管长按 / 滑键触摸、不改按键渲染（按键颜色、圆角、阴影保持系统原样），用于排查崩溃或显示问题；面板、工具栏、底栏照常。')
sw('Enabled','启用 KeyKit',True,'power','34C759',True)
sw('Debug','调试提示',False,'ladybug.fill','8E8E93')
sw('SafeMode','安全模式：不接管长按/不改按键渲染',False,'shield.lefthalf.filled','8E8E93')
g('备份','三个模块与外观设置打包成一个文件。导入前会自动备份当前配置。')
btn('导出全部配置','exportConfig','square.and.arrow.up','3478F6')
btn('导入全部配置','importConfig','square.and.arrow.down','3478F6')
g(None,'清除所有模块已保存的设置。')
btn('恢复默认设置','resetConfig','arrow.counterclockwise','FF3B30',True)
g(None,'KeyKit · iOS 15+ roothide · 和 ShellKit 联动需 ShellKit 1.4.61+')
btn('注销','respring','arrow.clockwise.circle','8E8E93')
save('Root','KeyKit')

# ---------------- 顶栏 ----------------
page()
g(None,'在上面的输入框里试顶栏，改动马上生效。App 自带输入栏的输入框（如备忘录、信息）不加顶栏。')
sw('ToolbarEnabled','启用顶栏',True,'power','7B5CFA',True)
g('动作')
nav('动作设置','editToolbar','square.grid.2x2','7B5CFA')
nav('脚本设置','editScript','curlybraces','FF9500')
nav('翻译设置','openTranslate','character.bubble','3478F6')
g('外观与布局')
nav('布局设置','openLayout','rectangle.split.3x1','32ADE6')
nav('键盘设置','openKeyboardOpts','keyboard','8E8E93')
g('反馈')
sw('Haptics','触感反馈',True,'waveform','FF2D55')
sw('Sound','音效反馈',False,'speaker.wave.2','FF9500')
sw('ButtonAnim','按钮动画',True,'sparkles','AF52DE')
backup('顶栏动作、脚本和布局')
save('Toolbar','顶栏')

# ---------------- 布局 ----------------
page()
g('顶栏布局','按钮多于一屏时左右滑动查看。')
lst('ToolbarPos','位置',['和候选栏共用','候选栏下方','键盘上方'],[0,2,1],0,'rectangle.split.1x2','34C759')
sw('CandAutoHide','没打字时收起候选栏',True,'rectangle.compress.vertical','FF9500')
lst('CandFont','候选词字体',['系统','苹方 中粗','苹方 细','宋体','苹方 粗'],[0,1,2,3,4],1,'textformat.alt','007AFF')
lst('CandSize','候选词字号',['默认','17','19','21','23'],[0,17,19,21,23],0,'textformat.size','5856D6')
lst('ToolbarHeight','工具栏高度',['紧凑','标准','宽松'],[0,1,2],0,'arrow.up.and.down','FF9F0A')
lst('ToolbarBtnSize','按钮大小',['小','中','大'],[0,1,2],0,'square.resize','FF9F0A')
lst('ToolbarRows','行数',['1 行','2 行','3 行'],[1,2,3],1,'list.number','5E5CE6')
sw('ToolbarLabels','显示文字',False,'textformat','AF52DE')
lst('ToolbarStyle','样式',['按键风格','平铺'],[0,1],0,'paintbrush.fill','FF2D55')
save('Layout','布局设置')

# ---------------- 键盘设置 ----------------
page()
g('输入框')
sw('ToolbarInWeb','网页输入框也加顶栏',False,'safari.fill','32ADE6')
sw('HideWebBar','隐藏输入框「完成」条',True,'xmark.rectangle','8E8E93')
g('动作菜单','「动作菜单」按钮或长按按钮时弹出的浮层。')
nav('编辑菜单内容','editMenu','ellipsis.circle.fill','8E8E93')
g('自定义文本','插入文本1~5 对应的内容。')
for i in range(1,6): nav(f'自定义文本{i}',f'editText{i}','text.badge.plus','5E5CE6')
txt('DateFormat','日期格式','yyyy-MM-dd','yyyy-MM-dd')
txt('TimeFormat','时间格式','HH:mm','HH:mm')
g('ShellKit 联动','装了 ShellKit 1.4.61 以上时，动作列表里的「区域截图、长截图、全屏翻译、识字、扫码、标记、套壳截图、答题」可以直接用。')
save('KeyboardOpts','键盘设置')

# ---------------- 翻译 / AI ----------------
page()
g('翻译','没填 AI Key 时用 Google 免费接口。')
lst('TranslateTarget','翻译成',['自动（中↔英）','简体中文','繁体中文','英语','日语','韩语','法语','德语','西班牙语','俄语'],['auto','zh-CN','zh-TW','en','ja','ko','fr','de','es','ru'],'auto','character.bubble.fill','32ADE6')
lst('TranslateEngine','翻译引擎',['自动','AI','Google'],[0,1,2],0,'globe','007AFF')
g('AI','支持任何 OpenAI 兼容接口（OpenAI、DeepSeek、通义、Kimi 等）。')
txt('AIBaseURL','接口地址','https://api.openai.com/v1','https://api.openai.com/v1')
txt('AIKey','API Key','','sk-...',True)
txt('AIModel','模型','gpt-4o-mini','gpt-4o-mini')
nav('AI 处理提示词','editAIPrompt','sparkles','AF52DE')
nav('AI 回复提示词','editAI2Prompt','bubble.left.and.bubble.right.fill','AF52DE')
lst('AIOutput','AI 处理结果',['替换原文','追加在后面'],[0,1],0,'arrow.triangle.swap','5E5CE6')
save('Translate','翻译与 AI')

# ---------------- 滑键 ----------------
page()
g(None,'在上面的输入框里试滑键，改动马上生效。')
sw('SwipeEnabled','启用滑键',True,'power','3478F6',True)
g('按键','按键的上、下、左、右滑和长按，可以输入文字或执行动作。')
nav('编辑按键','editSwipe','keyboard','3478F6')
nav('导入预设','importPreset','square.and.arrow.down.on.square','32ADE6')
g('功能')
sld('SwipeThreshold','滑动触发距离（点）',12,60,22,'slider.horizontal.3','5E5CE6')
sld('LongPressDelay','长按时长（秒）',0.25,1.2,0.45,'timer','FF9500')
g('标签','键帽右上角显示该键上滑（没有就下滑）的动作图标或文字。')
sw('SwipeHints','显示标签',True,'textformat.abc','FF9500')
backup('全部按键和设置')
save('Swipe','滑键')

# ---------------- 底栏 ----------------
page()
g(None,'替换键盘最下面一行（地球 / 麦克风那一行）的空白处。')
sw('DockEnabled','启用底栏',True,'power','20B486',True)
g('快捷方式','在“管理快捷方式”里增删、拖动排序，点某个快捷方式可设置长按动作。')
nav('管理快捷方式','editDock','square.grid.3x3','20B486')
g('显示','每页数量：超过的按钮放到下一页，左右滑动翻页（分页关闭时只显示前几个）。底栏模式：保留系统地球 / 麦克风时，快捷键排在它们中间。')
label('每页数量','square.grid.3x3.fill','20B486')
seg('DockPerPage',['1','2','3','4','5','6','7','8'],[1,2,3,4,5,6,7,8],6)
label('显示样式','textformat','20B486')
seg('DockStyle',['图标','文本'],[0,1],0)
label('底栏模式','globe','20B486')
seg('DockSysMode',['都隐藏','仅地球','仅听写','都保留'],[0,1,2,3],3)
sld('DockOffset','底栏下移',0,20,0,'arrow.down.to.line','20B486')
sw('DockLandscape','横屏显示',False,'rectangle.landscape.rotate','3478F6')
sw('DockPaging','分页',True,'rectangle.stack','5E5CE6')
backup('底栏快捷方式和显示设置')
save('Dock','底栏')

# ---------------- 键盘配色 ----------------
page()
g('键盘配色','开启后按下面的颜色绘制按键和键盘背景；没设置的颜色跟随系统。浅色、深色分别设置，跟随键盘的浅色 / 深色外观切换。颜色可在取色器里调透明度。修改后在上方输入框里试效果。')
sw('ColorsEnabled','启用键盘配色',False,'paintpalette.fill','FF9500',True)
g('字符键','字母、数字和符号键；英文键盘的空格也属于字符键。')
color('底色（浅色）','CharBgL'); color('底色（深色）','CharBgD'); color('文字颜色（浅色）','CharFgL'); color('文字颜色（深色）','CharFgD')
g('功能键','Shift、删除、123、地球仪等灰色按键；拼音键盘的空格和换行也属于功能键。')
color('底色（浅色）','FuncBgL'); color('底色（深色）','FuncBgD'); color('文字颜色（浅色）','FuncFgL'); color('文字颜色（深色）','FuncFgD')
g('阴影与描边','阴影是按键底部的硬投影（无模糊）：跟随系统 = 不改，关闭 = 去掉阴影，自定义 = 按下面的高度和颜色绘制。描边沿按键圆角绘制，粗细为 0 时关闭。')
label('阴影','square.2.layers.3d.bottom.filled','8E8E93')
seg('ShadowMode',['跟随系统','关闭','自定义'],[0,1,2],0)
color('阴影颜色（浅色）','ShadowColL'); color('阴影颜色（深色）','ShadowColD')
sld('ShadowH','阴影高度（自定义时，0–3 pt）',0,3,0.5,'arrow.down.to.line','8E8E93')
sld('StrokeW','描边粗细（0–2 pt，0 为关闭）',0,2,0,'square.dashed','8E8E93')
color('描边颜色（浅色）','StrokeColL'); color('描边颜色（深色）','StrokeColD')
g('键盘背景','开启玻璃质感时，底色作为玻璃的着色，浓度由下面的滑块决定；关闭玻璃质感时，底色是不透明的纯色背景。')
color('底色（浅色）','KbBgL'); color('底色（深色）','KbBgD')
sld('TintL','着色浓度（浅色）',0,1,0.5,'drop.fill','5E5CE6')
sld('TintD','着色浓度（深色）',0,1,0.45,'drop.fill','5E5CE6')
backup('键盘配色这一页的设置')
save('Colors','键盘配色')
