on run
    display notification "正在启动虚拟机和 Wi-Fi 热点，请稍候。" with title "AX900 热点"
    try
        set infoPath to (POSIX path of (path to me)) & "Contents/Info.plist"
        set controllerPath to do shell script "/usr/libexec/PlistBuddy -c 'Print :AX900ControllerPath' " & quoted form of infoPath
        with timeout of 240 seconds
            set resultText to do shell script "/usr/bin/python3 " & quoted form of controllerPath & " start"
            set connectionInfo to do shell script "/usr/bin/python3 " & quoted form of controllerPath & " info"
        end timeout
        display dialog "热点已就绪" & return & return & connectionInfo buttons {"好"} default button "好" with title "AX900 热点"
    on error errorText
        display dialog errorText buttons {"好"} default button "好" with icon caution with title "AX900 热点启动未完成"
    end try
end run
