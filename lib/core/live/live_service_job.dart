import 'dart:ffi';
import 'dart:io';

final class _BasicLimits extends Struct {
  @Int64()
  external int processUserTime;
  @Int64()
  external int jobUserTime;
  @Uint32()
  external int flags;
  @UintPtr()
  external int minimumWorkingSet;
  @UintPtr()
  external int maximumWorkingSet;
  @Uint32()
  external int activeProcessLimit;
  @UintPtr()
  external int affinity;
  @Uint32()
  external int priority;
  @Uint32()
  external int schedulingClass;
}

final class _ExtendedLimits extends Struct {
  external _BasicLimits basic;
  @Array(6)
  external Array<Uint64> ioCounters;
  @Array(4)
  external Array<UintPtr> memoryLimits;
}

/// Windows owns a kill-on-close Job; macOS owns a supervisor-created session.
final class LiveServiceJob {
  static final _kernel = DynamicLibrary.open('kernel32.dll');
  static final _close = _kernel
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  static final _openProcess = _kernel
      .lookupFunction<
        IntPtr Function(Uint32, Int32, Uint32),
        int Function(int, int, int)
      >('OpenProcess');
  static final _create = _kernel
      .lookupFunction<
        IntPtr Function(Pointer<Void>, Pointer<Void>),
        int Function(Pointer<Void>, Pointer<Void>)
      >('CreateJobObjectW');
  static final _getHeap = _kernel
      .lookupFunction<IntPtr Function(), int Function()>('GetProcessHeap');
  static final _alloc = _kernel
      .lookupFunction<
        Pointer<Void> Function(IntPtr, Uint32, UintPtr),
        Pointer<Void> Function(int, int, int)
      >('HeapAlloc');
  static final _free = _kernel
      .lookupFunction<
        Int32 Function(IntPtr, Uint32, Pointer<Void>),
        int Function(int, int, Pointer<Void>)
      >('HeapFree');
  static final _setInfo = _kernel
      .lookupFunction<
        Int32 Function(IntPtr, Int32, Pointer<Void>, Uint32),
        int Function(int, int, Pointer<Void>, int)
      >('SetInformationJobObject');
  static final _assign = _kernel
      .lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>(
        'AssignProcessToJobObject',
      );
  static const _jobObjectExtendedLimitInformation = 9;
  static const _killOnJobClose = 0x2000;
  static const _heapZeroMemory = 0x08;
  static const _processSetQuotaAndTerminate = 0x0101;

  static final _libc = DynamicLibrary.open('/usr/lib/libSystem.B.dylib');
  static final _getpgid = _libc
      .lookupFunction<Int32 Function(Int32), int Function(int)>('getpgid');
  static final _kill = _libc
      .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>('kill');

  final bool _processGroup;

  int _handle;
  LiveServiceJob._(this._handle, [this._processGroup = false]);

  static Future<LiveServiceJob> adopt(int pid) async {
    if (Platform.isMacOS) {
      final watch = Stopwatch()..start();
      while (pid > 1 && watch.elapsed < const Duration(seconds: 3)) {
        if (_kill(pid, 0) != 0) break;
        if (_getpgid(pid) == pid) {
          return LiveServiceJob._(pid, true);
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      throw const FormatException('无法管理脚本子进程，未启动服务');
    }
    if (!Platform.isWindows) {
      throw const FormatException('本机脚本服务目前支持 Windows 和 macOS');
    }
    const failure = FormatException('无法管理脚本子进程，未启动服务');
    final job = _create(nullptr, nullptr);
    if (job == 0) throw failure;
    final owned = LiveServiceJob._(job);
    try {
      final heap = _getHeap();
      final size = sizeOf<_ExtendedLimits>();
      final data = _alloc(heap, _heapZeroMemory, size);
      if (data == nullptr) throw failure;
      try {
        data.cast<_ExtendedLimits>().ref.basic.flags = _killOnJobClose;
        if (_setInfo(job, _jobObjectExtendedLimitInformation, data, size) ==
            0) {
          throw failure;
        }
      } finally {
        _free(heap, 0, data);
      }
      final child = _openProcess(_processSetQuotaAndTerminate, 0, pid);
      if (child == 0) throw failure;
      try {
        if (_assign(job, child) == 0) throw failure;
      } finally {
        _close(child);
      }
      return owned;
    } catch (_) {
      owned.close();
      rethrow;
    }
  }

  void close() {
    final handle = _handle;
    if (handle == 0) return;
    _handle = 0;
    if (_processGroup) {
      // Once the leader exits its native watchdog handles the remaining group.
      // Never signal an unverified (or our own application's) process group.
      if (_getpgid(handle) == handle) _kill(-handle, 9);
    } else {
      _close(handle);
    }
  }
}
