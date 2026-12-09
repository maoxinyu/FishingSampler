#define COBJMACROS
#define UNICODE
#define _UNICODE
#undef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <initguid.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <shlobj.h>
#include <shellapi.h>
#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>
#include "signal.h"

enum { LISTEN=1, SAVE, FOLDER, STOP, HOT_SAVE=10, HOT_FISH };
enum { FISHING_INTERVAL_MS = 10 * 60 * 1000 };
typedef enum { IDLE, RELEASE_KEYS, SETTLE, WAIT_BITE, AFTER_REEL, WAIT_FOR_TWO, WAIT_FOR_SPACE, WAIT_TO_RESUME } Phase;
static HWND window, listen_button, save_button, audio_label, fish_label, stop_button, target;
static HFONT font;
static IAudioClient *client;
static IAudioCaptureClient *capture;
static WAVEFORMATEX *format;
static int floating, sample_hotkey, fishing_hotkey, casts;
static Signal signal_data;
static Phase phase;
static ULONGLONG due, last_audio, cycle_deadline;

static void stop_fishing(const wchar_t *reason) {
    phase = IDLE;
    cycle_deadline = 0;
    target = NULL;
    signal_data.armed = signal_data.hit = 0;
    EnableWindow(stop_button,FALSE);
    SetWindowTextW(fish_label,reason);
}
static void close_audio(void) {
    KillTimer(window,1);
    if (sample_hotkey) UnregisterHotKey(window,HOT_SAVE);
    if (fishing_hotkey) UnregisterHotKey(window,HOT_FISH);
    sample_hotkey = fishing_hotkey = 0;
    if (client) IAudioClient_Stop(client);
    if (capture) IAudioCaptureClient_Release(capture);
    if (client) IAudioClient_Release(client);
    CoTaskMemFree(format);
    capture = NULL; client = NULL; format = NULL;
    SetWindowTextW(listen_button,L"开始监听");
    EnableWindow(save_button,FALSE);
    stop_fishing(L"钓鱼已停止");
}
static HRESULT open_audio(void) {
    IMMDeviceEnumerator *enumerator = NULL;
    IMMDevice *device = NULL;
    HRESULT hr = CoCreateInstance(&CLSID_MMDeviceEnumerator,NULL,CLSCTX_ALL,
                                 &IID_IMMDeviceEnumerator,(void**)&enumerator);
    if (SUCCEEDED(hr)) hr = IMMDeviceEnumerator_GetDefaultAudioEndpoint(enumerator,eRender,eConsole,&device);
    if (SUCCEEDED(hr)) hr = IMMDevice_Activate(device,&IID_IAudioClient,CLSCTX_ALL,NULL,(void**)&client);
    if (device) IMMDevice_Release(device);
    if (enumerator) IMMDeviceEnumerator_Release(enumerator);
    if (FAILED(hr)) return hr;
    hr = IAudioClient_GetMixFormat(client,&format);
    if (FAILED(hr)) return hr;
    unsigned tag = format->wFormatTag;
    if (tag == WAVE_FORMAT_EXTENSIBLE && format->cbSize >= 22)
        tag = ((WAVEFORMATEXTENSIBLE*)format)->SubFormat.Data1;
    unsigned bits = format->wBitsPerSample;
    floating = tag == WAVE_FORMAT_IEEE_FLOAT;
    if ((!floating && tag != WAVE_FORMAT_PCM) ||
        (floating ? bits != 32 : bits!=8 && bits!=16 && bits!=24 && bits!=32) ||
        !format->nChannels || !format->nSamplesPerSec ||
        format->nBlockAlign != format->nChannels*(bits/8)) return AUDCLNT_E_UNSUPPORTED_FORMAT;
    hr = IAudioClient_Initialize(client,AUDCLNT_SHAREMODE_SHARED,AUDCLNT_STREAMFLAGS_LOOPBACK,
                                 2000000,0,format,NULL);
    if (SUCCEEDED(hr)) hr = IAudioClient_GetService(client,&IID_IAudioCaptureClient,(void**)&capture);
    if (SUCCEEDED(hr)) hr = IAudioClient_Start(client);
    if (FAILED(hr)) return hr;
    memset(&signal_data,0,sizeof(signal_data));
    last_audio = 0;
    if (!SetTimer(window,1,20,NULL)) return E_FAIL;
    sample_hotkey = RegisterHotKey(window,HOT_SAVE,MOD_CONTROL|MOD_ALT|MOD_NOREPEAT,'S');
    fishing_hotkey = RegisterHotKey(window,HOT_FISH,MOD_CONTROL|MOD_ALT|MOD_NOREPEAT,'F');
    SetWindowTextW(listen_button,L"停止监听");
    EnableWindow(save_button,TRUE);
    SetWindowTextW(audio_label,sample_hotkey ? L"正在监听默认播放设备 · Ctrl + Alt + S 保存最近 3 秒"
                       : L"正在监听 · 采样快捷键被占用，可点击保存按钮");
    SetWindowTextW(fish_label,fishing_hotkey ? L"切回魔兽，按 Ctrl + Alt + F 开始或停止钓鱼"
                       : L"钓鱼快捷键被占用，请释放 Ctrl + Alt + F 后重新监听");
    return S_OK;
}
static float channel_value(const BYTE *p, unsigned bytes) {
    if (floating) { float x; memcpy(&x,p,4); return x; }
    if (bytes == 1) return ((int)p[0]-128)/128.f;
    uint32_t raw = 0;
    for (unsigned i=0;i<bytes;++i) raw |= (uint32_t)p[i] << (8*i);
    return (int32_t)(raw << (32-8*bytes))/2147483648.f;
}
static HRESULT drain_audio(void) {
    UINT32 available;
    HRESULT hr;
    while (SUCCEEDED(hr = IAudioCaptureClient_GetNextPacketSize(capture,&available)) && available) {
        BYTE *data;
        UINT32 frames;
        DWORD flags;
        hr = IAudioCaptureClient_GetBuffer(capture,&data,&frames,&flags,NULL,NULL);
        if (FAILED(hr)) break;
        if ((flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY) ||
            (last_audio && GetTickCount64()-last_audio > 500)) {
            int armed = signal_data.armed;
            memset(&signal_data,0,sizeof(signal_data));
            signal_data.armed = armed;
        }
        unsigned bytes = format->wBitsPerSample/8;
        for (UINT32 i=0;i<frames;++i) {
            float value = 0;
            if (!(flags & AUDCLNT_BUFFERFLAGS_SILENT)) {
                const BYTE *p = data + i*format->nBlockAlign;
                for (unsigned c=0;c<format->nChannels;++c) value += channel_value(p+c*bytes,bytes);
                value /= format->nChannels;
            }
            feed_sample(&signal_data,value,format->nSamplesPerSec);
        }
        last_audio = GetTickCount64();
        hr = IAudioCaptureClient_ReleaseBuffer(capture,frames);
        if (FAILED(hr)) break;
    }
    return hr;
}
static int game_window(HWND h) {
    DWORD pid = 0;
    GetWindowThreadProcessId(h,&pid);
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION,FALSE,pid);
    if (!process) return 0;
    wchar_t path[32768]; DWORD length = ARRAYSIZE(path);
    BOOL ok = QueryFullProcessImageNameW(process,0,path,&length);
    CloseHandle(process);
    if (!ok) return 0;
    wchar_t *name = wcsrchr(path,L'\\');
    if (!name) return 0;
    return !_wcsicmp(name+1,L"Wow.exe") || !_wcsicmp(name+1,L"WowClassic.exe") ||
           !_wcsicmp(name+1,L"WowForever.exe") || !_wcsicmp(name+1,L"Wow-64.exe");
}
static int key_down(int vk) { return (GetAsyncKeyState(vk)&0x8000) != 0; }
static int modifiers(void) {
    return key_down(VK_CONTROL)||key_down(VK_MENU)||key_down(VK_SHIFT)||key_down(VK_LWIN)||key_down(VK_RWIN);
}
static int press_game_key(WORD key) {
    if (!target || GetForegroundWindow()!=target || modifiers() || key_down(key)) {
        stop_fishing(L"已停止 · 请保持游戏前台并松开修饰键和动作键");
        return 0;
    }
    INPUT pair[2] = {0};
    pair[0].type = INPUT_KEYBOARD;
    pair[0].ki.wScan = (WORD)MapVirtualKeyW(key,MAPVK_VK_TO_VSC);
    pair[0].ki.wVk = key;
    pair[1] = pair[0];
    pair[1].ki.dwFlags |= KEYEVENTF_KEYUP;
    UINT sent = SendInput(2,pair,sizeof(INPUT));
    if (sent==2) return 1;
    if (sent==1) SendInput(1,&pair[1],sizeof(INPUT));
    stop_fishing(L"按键发送失败 · 请让游戏和工具以相同权限运行");
    return 0;
}
static unsigned recast_delay_ms(void) {
    // Pick one of 18 tenths: 1.1 through 1.9, or 2.1 through 2.9 seconds.
    unsigned tenth = 11 + (unsigned)rand() % 18;
    if (tenth >= 20) ++tenth;
    return tenth * 100;
}

static void fishing_tick(ULONGLONG now) {
    if (phase==IDLE) return;
    if (GetForegroundWindow()!=target) { stop_fishing(L"已停止 · 游戏离开前台"); return; }
    if (phase==RELEASE_KEYS && (modifiers() || key_down('F'))) {
        if (now>=due) stop_fishing(L"已停止 · 启动后请松开快捷键");
        return;
    }
    if (cycle_deadline && now >= cycle_deadline) {
        signal_data.armed = signal_data.hit = 0;
        if (!press_game_key('3')) return;
        cycle_deadline = 0;
        phase = WAIT_FOR_TWO;
        due = now + 1000;
        SetWindowTextW(fish_label,L"已暂停钓鱼 · 已按主键盘 3，1 秒后按 2");
        return;
    }
    wchar_t status[120];
    switch (phase) {
    case WAIT_FOR_TWO:
        if (now < due) break;
        if (!press_game_key('2')) break;
        phase = WAIT_FOR_SPACE;
        due = now + 6000;
        SetWindowTextW(fish_label,L"已按主键盘 2 · 6 秒后按空格");
        break;
    case WAIT_FOR_SPACE:
        if (now < due) break;
        if (!press_game_key(VK_SPACE)) break;
        phase = WAIT_TO_RESUME;
        due = now + 2000;
        SetWindowTextW(fish_label,L"已按空格 · 2 秒后恢复钓鱼");
        break;
    case WAIT_TO_RESUME:
    case AFTER_REEL:
        if (now<due) break;
        /* fall through */
    case RELEASE_KEYS:
        if (!press_game_key(VK_F12)) break;
        if (!cycle_deadline) cycle_deadline = now + FISHING_INTERVAL_MS;
        ++casts; phase=SETTLE; due=now+2000;
        swprintf(status,ARRAYSIZE(status),L"第 %d 杆 · 已按 F12 甩杆",casts);
        SetWindowTextW(fish_label,status);
        break;
    case SETTLE:
        if (now<due) break;
        memset(&signal_data.detector,0,sizeof(signal_data.detector));
        signal_data.armed=1; signal_data.hit=0;
        phase=WAIT_BITE; due=now+35000;
        swprintf(status,ARRAYSIZE(status),L"第 %d 杆 · 等待咬钩",casts);
        SetWindowTextW(fish_label,status);
        break;
    case WAIT_BITE:
        if (now>=due) { stop_fishing(L"35 秒未识别到咬钩声，已停止"); break; }
        if (!signal_data.hit) break;
        if (!press_game_key(VK_F12)) break;
        const unsigned delay = recast_delay_ms();
        phase=AFTER_REEL; due=GetTickCount64()+delay;
        swprintf(status,ARRAYSIZE(status),L"第 %d 杆 · 已按 F12 收杆，%u.%u 秒后甩杆",casts,delay/1000,(delay%1000)/100);
        SetWindowTextW(fish_label,status);
        break;
    default: break;
    }
}
static int sample_folder(wchar_t *path) {
    wchar_t music[MAX_PATH];
    if (FAILED(SHGetFolderPathW(NULL,CSIDL_MYMUSIC|CSIDL_FLAG_CREATE,NULL,0,music)) ||
        swprintf(path,MAX_PATH,L"%ls\\鱼漂声音样本",music)<0) return 0;
    return CreateDirectoryW(path,NULL) || GetLastError()==ERROR_ALREADY_EXISTS;
}
static void save_clip(void) {
    if (signal_data.count < CLIP_FRAMES || GetTickCount64()-last_audio>500) {
        SetWindowTextW(audio_label,L"请播放游戏声音并至少监听 3 秒，再保存样本"); return;
    }
    wchar_t folder[MAX_PATH], path[MAX_PATH], name[100], msg[160];
    SYSTEMTIME t; GetLocalTime(&t);
    swprintf(name,ARRAYSIZE(name),L"鱼漂-%04u%02u%02u-%02u%02u%02u-%03u.wav",
             t.wYear,t.wMonth,t.wDay,t.wHour,t.wMinute,t.wSecond,t.wMilliseconds);
    if (!sample_folder(folder) || swprintf(path,MAX_PATH,L"%ls\\%ls",folder,name)<0) {
        SetWindowTextW(audio_label,L"无法创建样本目录或文件路径过长"); return;
    }
    HANDLE f=CreateFileW(path,GENERIC_WRITE,0,NULL,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,NULL);
    if (f==INVALID_HANDLE_VALUE) { SetWindowTextW(audio_label,L"创建 WAV 失败，请检查音乐文件夹写入权限"); return; }
    BYTE header[44] = {'R','I','F','F',0,0,0,0,'W','A','V','E','f','m','t',' ',16,0,0,0,1,0,1,0,
                       0x80,0xbb,0,0,0,0x77,1,0,2,0,16,0,'d','a','t','a'};
    uint32_t size=CLIP_FRAMES*2, riff=size+36;
    memcpy(header+4,&riff,4); memcpy(header+40,&size,4);
    DWORD written, tail=(CLIP_FRAMES-signal_data.next)*2, head=size-tail;
    BOOL ok = WriteFile(f,header,sizeof(header),&written,NULL) && written==sizeof(header) &&
              WriteFile(f,signal_data.clip+signal_data.next,tail,&written,NULL) && written==tail &&
              WriteFile(f,signal_data.clip,head,&written,NULL) && written==head;
    CloseHandle(f);
    if (!ok) { DeleteFileW(path); SetWindowTextW(audio_label,L"WAV 写入失败，请检查磁盘空间"); return; }
    swprintf(msg,ARRAYSIZE(msg),L"已保存 %ls",name);
    SetWindowTextW(audio_label,msg);
}
static HWND control(const wchar_t *kind,const wchar_t *title,int id,int x,int y,int w,int h) {
    HWND child=CreateWindowW(kind,title,WS_CHILD|WS_VISIBLE,x,y,w,h,window,(HMENU)(INT_PTR)id,NULL,NULL);
    SendMessageW(child,WM_SETFONT,(WPARAM)font,TRUE);
    return child;
}
static void audio_error(HRESULT hr) {
    close_audio();
    wchar_t text[130];
    swprintf(text,ARRAYSIZE(text),L"系统音频不可用（0x%08lX），请检查默认播放设备后重新监听",(unsigned long)hr);
    SetWindowTextW(audio_label,text);
}
static LRESULT CALLBACK messages(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp) {
    switch(msg) {
    case WM_CREATE:
        window=hwnd;
        font=CreateFontW(-16,0,0,0,FW_NORMAL,0,0,0,DEFAULT_CHARSET,0,0,CLEARTYPE_QUALITY,0,L"Microsoft YaHei UI");
        control(L"STATIC",L"系统音频采样  ·  48 kHz 单声道 WAV",0,20,18,510,23);
        audio_label=control(L"STATIC",L"点击开始监听，然后切回魔兽世界",0,20,50,515,42);
        listen_button=control(L"BUTTON",L"开始监听",LISTEN,20,99,108,32);
        save_button=control(L"BUTTON",L"保存最近 3 秒",SAVE,138,99,145,32);
        control(L"BUTTON",L"打开样本文件夹",FOLDER,293,99,150,32);
        EnableWindow(save_button,FALSE);
        control(L"STATIC",L"在 BetterFishing 的钓鱼按键设置中将 F12 绑定为钓鱼动作",0,20,155,520,24);
        fish_label=control(L"STATIC",L"游戏前台按 Ctrl + Alt + F 开始或停止钓鱼",0,20,189,515,42);
        stop_button=control(L"BUTTON",L"停止钓鱼",STOP,20,239,108,32);
        EnableWindow(stop_button,FALSE);
        return 0;
    case WM_COMMAND:
        switch(LOWORD(wp)) {
        case LISTEN:
            if (client) { close_audio(); SetWindowTextW(audio_label,L"已停止监听"); }
            else { HRESULT hr=open_audio(); if (FAILED(hr)) audio_error(hr); }
            break;
        case SAVE: if (capture) save_clip(); break;
        case STOP: stop_fishing(L"钓鱼已停止"); break;
        case FOLDER: {
            wchar_t folder[MAX_PATH];
            if (!sample_folder(folder) || (INT_PTR)ShellExecuteW(hwnd,L"open",folder,NULL,NULL,SW_SHOWNORMAL)<=32)
                SetWindowTextW(audio_label,L"无法打开样本文件夹");
            break;
        }}
        return 0;
    case WM_HOTKEY:
        if (!capture) return 0;
        if (wp==HOT_SAVE) save_clip();
        if (wp==HOT_FISH) {
            if (phase!=IDLE) stop_fishing(L"钓鱼已停止");
            else if (!game_window(GetForegroundWindow())) stop_fishing(L"请将魔兽世界游戏窗口置于前台");
            else {
                target=GetForegroundWindow();
                if (!game_window(target)) { stop_fishing(L"请将魔兽世界游戏窗口置于前台"); return 0; }
                ULONGLONG start = GetTickCount64();
                casts=0; phase=RELEASE_KEYS; due=start+3000;
                cycle_deadline=start+FISHING_INTERVAL_MS;
                EnableWindow(stop_button,TRUE);
            }
        }
        return 0;
    case WM_TIMER: {
        if (!capture) return 0;
        HRESULT hr=drain_audio();
        if (FAILED(hr)) audio_error(hr);
        else fishing_tick(GetTickCount64());
        return 0;
    }
    case WM_DESTROY:
        close_audio(); DeleteObject(font); PostQuitMessage(0); return 0;
    }
    return DefWindowProcW(hwnd,msg,wp,lp);
}
int WINAPI WinMain(HINSTANCE inst,HINSTANCE prev,LPSTR args,int show) {
    (void)prev;(void)args;
    srand((unsigned)GetTickCount64() ^ GetCurrentProcessId());
    HRESULT hr=CoInitializeEx(NULL,COINIT_APARTMENTTHREADED);
    if (FAILED(hr)) return 1;
    WNDCLASSW cls={0};
    cls.lpfnWndProc=messages;cls.hInstance=inst;cls.lpszClassName=L"ForeverFishingSampler";
    cls.hCursor=LoadCursorW(NULL,IDC_ARROW);cls.hbrBackground=(HBRUSH)(COLOR_BTNFACE+1);
    RegisterClassW(&cls);
    DWORD style=WS_OVERLAPPED|WS_CAPTION|WS_SYSMENU|WS_MINIMIZEBOX;
    RECT rect={0,0,550,292}; AdjustWindowRect(&rect,style,FALSE);
    HWND hwnd=CreateWindowW(cls.lpszClassName,L"鱼漂声音采样",style,CW_USEDEFAULT,CW_USEDEFAULT,
                            rect.right-rect.left,rect.bottom-rect.top,NULL,NULL,inst,NULL);
    if (!hwnd) { CoUninitialize(); return 1; }
    ShowWindow(hwnd,show);
    MSG message;
    while (GetMessageW(&message,NULL,0,0)>0) { TranslateMessage(&message); DispatchMessageW(&message); }
    CoUninitialize();
    return 0;
}
