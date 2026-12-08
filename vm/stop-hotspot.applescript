on run
    display notification "正在正常关闭热点和专用虚拟机。" with title "AX900 热点"
    try
        set infoPath to (POSIX path of (path to me)) & "Contents/Info.plist"
        set controllerPath to do shell script "/usr/libexec/PlistBuddy -c 'Print :AX900ControllerPath' " & quoted form of infoPath
        with timeout of 90 seconds
            set resultText to do shell script "/usr/bin/python3 " & quoted form of controllerPath & " stop"
        end timeout
        display dialog "热点和专用虚拟机已停止。Mac 原有网络不受影响。" buttons {"好"} default button "好" with title "AX900 热点"
    on error errorText
        display dialog errorText buttons {"好"} default button "好" with icon caution with title "AX900 热点停止未完成"
    end try
end run
