#include "ImageFlipShellExt.h"
#include "resource.h"

#include <shobjidl_core.h>

#include <algorithm>
#include <cstdint>
#include <cwchar>
#include <new>
#include <string>
#include <utility>
#include <vector>

const CLSID CLSID_ImageFlipHorizontal =
    {0x608272a3, 0xe666, 0x4630, {0xac, 0x34, 0x56, 0x1c, 0x6d, 0xfc, 0xe2, 0x7a}};

const CLSID CLSID_ImageFlipVertical =
    {0xb62a3463, 0x9fb1, 0x47eb, {0x8c, 0x28, 0xcb, 0x8c, 0x5b, 0xf9, 0x54, 0x75}};

namespace
{
HMODULE g_module = nullptr;
volatile LONG g_dllReferenceCount = 0;

constexpr size_t kMaximumCommandLineLength = 32767;
constexpr size_t kCommandLineSafetyLimit = 30000;
constexpr wchar_t kPersonalizeRegistryPath[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";

void ModuleAddRef() noexcept
{
    InterlockedIncrement(&g_dllReferenceCount);
}

void ModuleRelease() noexcept
{
    InterlockedDecrement(&g_dllReferenceCount);
}

bool AppsUseLightTheme() noexcept
{
    DWORD value = 1;
    DWORD valueSize = sizeof(value);
    const LSTATUS status = RegGetValueW(
        HKEY_CURRENT_USER,
        kPersonalizeRegistryPath,
        L"AppsUseLightTheme",
        RRF_RT_REG_DWORD,
        nullptr,
        &value,
        &valueSize);

    return status != ERROR_SUCCESS || value != 0;
}

HRESULT DuplicateString(const wchar_t* source, LPWSTR* destination) noexcept
{
    if (destination == nullptr)
    {
        return E_POINTER;
    }

    *destination = nullptr;
    if (source == nullptr)
    {
        return E_INVALIDARG;
    }

    const size_t characterCount = std::wcslen(source) + 1;
    if (characterCount > (SIZE_MAX / sizeof(wchar_t)))
    {
        return E_OUTOFMEMORY;
    }

    auto* copy = static_cast<wchar_t*>(CoTaskMemAlloc(characterCount * sizeof(wchar_t)));
    if (copy == nullptr)
    {
        return E_OUTOFMEMORY;
    }

    CopyMemory(copy, source, characterCount * sizeof(wchar_t));
    *destination = copy;
    return S_OK;
}

HRESULT GetModulePath(std::wstring& modulePath)
{
    std::vector<wchar_t> buffer(512);

    for (;;)
    {
        SetLastError(ERROR_SUCCESS);
        const DWORD length = GetModuleFileNameW(
            g_module,
            buffer.data(),
            static_cast<DWORD>(buffer.size()));

        if (length == 0)
        {
            return HRESULT_FROM_WIN32(GetLastError());
        }

        if (length < buffer.size() - 1)
        {
            modulePath.assign(buffer.data(), length);
            return S_OK;
        }

        if (buffer.size() >= kMaximumCommandLineLength)
        {
            return HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER);
        }

        buffer.resize(std::min(buffer.size() * 2, kMaximumCommandLineLength));
    }
}

HRESULT GetBackendPath(std::wstring& backendPath, std::wstring& backendDirectory)
{
    std::wstring modulePath;
    HRESULT result = GetModulePath(modulePath);
    if (FAILED(result))
    {
        return result;
    }

    const size_t separator = modulePath.find_last_of(L"\\/");
    if (separator == std::wstring::npos)
    {
        return HRESULT_FROM_WIN32(ERROR_BAD_PATHNAME);
    }

    backendDirectory.assign(modulePath, 0, separator);
    backendPath = backendDirectory + L"\\ImageFlip.exe";

    const DWORD attributes = GetFileAttributesW(backendPath.c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES)
    {
        const DWORD error = GetLastError();
        return HRESULT_FROM_WIN32(error == ERROR_SUCCESS ? ERROR_FILE_NOT_FOUND : error);
    }
    if ((attributes & FILE_ATTRIBUTE_DIRECTORY) != 0)
    {
        return HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND);
    }

    return S_OK;
}

bool HasSupportedImageExtension(const wchar_t* filePath) noexcept
{
    if (filePath == nullptr || filePath[0] == L'\0')
    {
        return false;
    }

    const wchar_t* fileName = filePath;
    for (const wchar_t* cursor = filePath; *cursor != L'\0'; ++cursor)
    {
        if (*cursor == L'\\' || *cursor == L'/')
        {
            fileName = cursor + 1;
        }
    }

    const wchar_t* extension = nullptr;
    for (const wchar_t* cursor = fileName; *cursor != L'\0'; ++cursor)
    {
        if (*cursor == L'.')
        {
            extension = cursor;
        }
    }

    if (extension == nullptr || extension == fileName)
    {
        return false;
    }

    static constexpr const wchar_t* kSupportedExtensions[] =
    {
        L".png",
        L".jpg",
        L".jpeg",
        L".bmp",
        L".gif",
        L".tif",
        L".tiff",
    };

    for (const wchar_t* supportedExtension : kSupportedExtensions)
    {
        if (CompareStringOrdinal(
                extension,
                -1,
                supportedExtension,
                -1,
                TRUE) == CSTR_EQUAL)
        {
            return true;
        }
    }

    return false;
}

bool IsSupportedImageFilePath(const wchar_t* filePath) noexcept
{
    if (!HasSupportedImageExtension(filePath))
    {
        return false;
    }

    const DWORD attributes = GetFileAttributesW(filePath);
    return attributes != INVALID_FILE_ATTRIBUTES &&
        (attributes & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

std::wstring QuoteCommandLineArgument(const std::wstring& argument)
{
    std::wstring quoted;
    quoted.reserve(argument.size() + 2);
    quoted.push_back(L'"');

    size_t backslashCount = 0;
    for (const wchar_t character : argument)
    {
        if (character == L'\\')
        {
            ++backslashCount;
            continue;
        }

        if (character == L'"')
        {
            quoted.append(backslashCount * 2 + 1, L'\\');
            quoted.push_back(L'"');
        }
        else
        {
            quoted.append(backslashCount, L'\\');
            quoted.push_back(character);
        }
        backslashCount = 0;
    }

    quoted.append(backslashCount * 2, L'\\');
    quoted.push_back(L'"');
    return quoted;
}

HRESULT StartBackendProcess(
    const std::wstring& backendPath,
    const std::wstring& backendDirectory,
    std::wstring commandLine) noexcept
{
    STARTUPINFOW startupInfo{};
    startupInfo.cb = sizeof(startupInfo);
    PROCESS_INFORMATION processInfo{};

    const BOOL started = CreateProcessW(
        backendPath.c_str(),
        commandLine.data(),
        nullptr,
        nullptr,
        FALSE,
        CREATE_UNICODE_ENVIRONMENT | CREATE_DEFAULT_ERROR_MODE | CREATE_NO_WINDOW,
        nullptr,
        backendDirectory.c_str(),
        &startupInfo,
        &processInfo);

    if (!started)
    {
        return HRESULT_FROM_WIN32(GetLastError());
    }

    CloseHandle(processInfo.hThread);
    CloseHandle(processInfo.hProcess);
    return S_OK;
}

HRESULT InvokeBackend(FlipDirection direction, const std::vector<std::wstring>& filePaths)
{
    std::wstring backendPath;
    std::wstring backendDirectory;
    HRESULT result = GetBackendPath(backendPath, backendDirectory);
    if (FAILED(result))
    {
        return result;
    }

    const wchar_t* directionArgument =
        direction == FlipDirection::Horizontal ? L"--horizontal" : L"--vertical";
    const std::wstring commandPrefix =
        QuoteCommandLineArgument(backendPath) + L" --quiet " + directionArgument;

    std::wstring commandLine = commandPrefix;
    size_t pathsInBatch = 0;

    for (const std::wstring& filePath : filePaths)
    {
        const std::wstring quotedPath = QuoteCommandLineArgument(filePath);
        const size_t requiredLength = commandLine.size() + 1 + quotedPath.size() + 1;

        if (requiredLength > kCommandLineSafetyLimit && pathsInBatch != 0)
        {
            result = StartBackendProcess(backendPath, backendDirectory, std::move(commandLine));
            if (FAILED(result))
            {
                return result;
            }
            commandLine = commandPrefix;
            pathsInBatch = 0;
        }

        if (commandLine.size() + 1 + quotedPath.size() + 1 > kMaximumCommandLineLength)
        {
            return HRESULT_FROM_WIN32(ERROR_FILENAME_EXCED_RANGE);
        }

        commandLine.push_back(L' ');
        commandLine.append(quotedPath);
        ++pathsInBatch;
    }

    return pathsInBatch == 0
        ? S_FALSE
        : StartBackendProcess(backendPath, backendDirectory, std::move(commandLine));
}

class ExplorerCommand final : public IExplorerCommand
{
public:
    ExplorerCommand(FlipDirection direction, const CLSID& classId) noexcept
        : direction_(direction), classId_(classId)
    {
        ModuleAddRef();
    }

    ExplorerCommand(const ExplorerCommand&) = delete;
    ExplorerCommand& operator=(const ExplorerCommand&) = delete;

    IFACEMETHODIMP QueryInterface(REFIID interfaceId, void** object) noexcept override
    {
        if (object == nullptr)
        {
            return E_POINTER;
        }

        *object = nullptr;
        if (IsEqualIID(interfaceId, IID_IUnknown) ||
            IsEqualIID(interfaceId, IID_IExplorerCommand))
        {
            *object = static_cast<IExplorerCommand*>(this);
            AddRef();
            return S_OK;
        }
        return E_NOINTERFACE;
    }

    IFACEMETHODIMP_(ULONG) AddRef() noexcept override
    {
        return static_cast<ULONG>(InterlockedIncrement(&referenceCount_));
    }

    IFACEMETHODIMP_(ULONG) Release() noexcept override
    {
        const LONG remaining = InterlockedDecrement(&referenceCount_);
        if (remaining == 0)
        {
            delete this;
            return 0;
        }
        return static_cast<ULONG>(remaining);
    }

    IFACEMETHODIMP GetTitle(IShellItemArray*, LPWSTR* title) noexcept override
    {
        return DuplicateString(
            direction_ == FlipDirection::Horizontal ? L"水平翻转" : L"垂直翻转",
            title);
    }

    IFACEMETHODIMP GetIcon(IShellItemArray*, LPWSTR* icon) noexcept override
    {
        if (icon == nullptr)
        {
            return E_POINTER;
        }
        *icon = nullptr;

        try
        {
            std::wstring modulePath;
            HRESULT result = GetModulePath(modulePath);
            if (FAILED(result))
            {
                return result;
            }

            const bool lightTheme = AppsUseLightTheme();
            const int resourceId = direction_ == FlipDirection::Horizontal
                ? (lightTheme
                    ? IDI_IMAGE_FLIP_HORIZONTAL_LIGHT
                    : IDI_IMAGE_FLIP_HORIZONTAL_DARK)
                : (lightTheme
                    ? IDI_IMAGE_FLIP_VERTICAL_LIGHT
                    : IDI_IMAGE_FLIP_VERTICAL_DARK);
            const std::wstring resourceReference =
                modulePath + L",-" + std::to_wstring(resourceId);
            return DuplicateString(resourceReference.c_str(), icon);
        }
        catch (const std::bad_alloc&)
        {
            return E_OUTOFMEMORY;
        }
        catch (...)
        {
            return E_FAIL;
        }
    }

    IFACEMETHODIMP GetToolTip(IShellItemArray*, LPWSTR* toolTip) noexcept override
    {
        return DuplicateString(
            direction_ == FlipDirection::Horizontal
                ? L"将所选图像左右镜像翻转"
                : L"将所选图像上下镜像翻转",
            toolTip);
    }

    IFACEMETHODIMP GetCanonicalName(GUID* commandName) noexcept override
    {
        if (commandName == nullptr)
        {
            return E_POINTER;
        }
        *commandName = classId_;
        return S_OK;
    }

    IFACEMETHODIMP GetState(
        IShellItemArray* itemArray,
        BOOL,
        EXPCMDSTATE* commandState) noexcept override
    {
        if (commandState == nullptr)
        {
            return E_POINTER;
        }

        *commandState = ECS_HIDDEN;
        if (itemArray == nullptr)
        {
            return S_OK;
        }

        DWORD itemCount = 0;
        HRESULT result = itemArray->GetCount(&itemCount);
        if (FAILED(result))
        {
            return S_OK;
        }
        if (itemCount == 0)
        {
            return S_OK;
        }

        for (DWORD index = 0; index < itemCount; ++index)
        {
            IShellItem* item = nullptr;
            result = itemArray->GetItemAt(index, &item);
            if (FAILED(result) || item == nullptr)
            {
                return S_OK;
            }

            LPWSTR filePath = nullptr;
            result = item->GetDisplayName(SIGDN_FILESYSPATH, &filePath);
            item->Release();

            const bool isSupported = SUCCEEDED(result) &&
                IsSupportedImageFilePath(filePath);
            CoTaskMemFree(filePath);

            if (!isSupported)
            {
                return S_OK;
            }
        }

        *commandState = ECS_ENABLED;
        return S_OK;
    }

    IFACEMETHODIMP Invoke(IShellItemArray* itemArray, IBindCtx*) noexcept override
    {
        if (itemArray == nullptr)
        {
            return E_INVALIDARG;
        }

        try
        {
            DWORD itemCount = 0;
            HRESULT result = itemArray->GetCount(&itemCount);
            if (FAILED(result))
            {
                return result;
            }
            if (itemCount == 0)
            {
                return S_FALSE;
            }

            std::vector<std::wstring> filePaths;
            filePaths.reserve(itemCount);
            HRESULT firstPathError = S_OK;

            for (DWORD index = 0; index < itemCount; ++index)
            {
                IShellItem* item = nullptr;
                result = itemArray->GetItemAt(index, &item);
                if (FAILED(result))
                {
                    if (SUCCEEDED(firstPathError))
                    {
                        firstPathError = result;
                    }
                    continue;
                }

                LPWSTR filePath = nullptr;
                result = item->GetDisplayName(SIGDN_FILESYSPATH, &filePath);
                item->Release();

                if (FAILED(result))
                {
                    if (SUCCEEDED(firstPathError))
                    {
                        firstPathError = result;
                    }
                    continue;
                }

                if (filePath != nullptr && filePath[0] != L'\0')
                {
                    filePaths.emplace_back(filePath);
                }
                CoTaskMemFree(filePath);
            }

            if (filePaths.empty())
            {
                return FAILED(firstPathError)
                    ? firstPathError
                    : HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND);
            }

            return InvokeBackend(direction_, filePaths);
        }
        catch (const std::bad_alloc&)
        {
            return E_OUTOFMEMORY;
        }
        catch (...)
        {
            return E_FAIL;
        }
    }

    IFACEMETHODIMP GetFlags(EXPCMDFLAGS* flags) noexcept override
    {
        if (flags == nullptr)
        {
            return E_POINTER;
        }
        *flags = ECF_DEFAULT;
        return S_OK;
    }

    IFACEMETHODIMP EnumSubCommands(IEnumExplorerCommand** commands) noexcept override
    {
        if (commands == nullptr)
        {
            return E_POINTER;
        }
        *commands = nullptr;
        return E_NOTIMPL;
    }

private:
    ~ExplorerCommand()
    {
        ModuleRelease();
    }

    volatile LONG referenceCount_ = 1;
    FlipDirection direction_;
    CLSID classId_;
};

class ExplorerCommandClassFactory final : public IClassFactory
{
public:
    ExplorerCommandClassFactory(FlipDirection direction, const CLSID& classId) noexcept
        : direction_(direction), classId_(classId)
    {
        ModuleAddRef();
    }

    ExplorerCommandClassFactory(const ExplorerCommandClassFactory&) = delete;
    ExplorerCommandClassFactory& operator=(const ExplorerCommandClassFactory&) = delete;

    IFACEMETHODIMP QueryInterface(REFIID interfaceId, void** object) noexcept override
    {
        if (object == nullptr)
        {
            return E_POINTER;
        }

        *object = nullptr;
        if (IsEqualIID(interfaceId, IID_IUnknown) ||
            IsEqualIID(interfaceId, IID_IClassFactory))
        {
            *object = static_cast<IClassFactory*>(this);
            AddRef();
            return S_OK;
        }
        return E_NOINTERFACE;
    }

    IFACEMETHODIMP_(ULONG) AddRef() noexcept override
    {
        return static_cast<ULONG>(InterlockedIncrement(&referenceCount_));
    }

    IFACEMETHODIMP_(ULONG) Release() noexcept override
    {
        const LONG remaining = InterlockedDecrement(&referenceCount_);
        if (remaining == 0)
        {
            delete this;
            return 0;
        }
        return static_cast<ULONG>(remaining);
    }

    IFACEMETHODIMP CreateInstance(
        IUnknown* outerUnknown,
        REFIID interfaceId,
        void** object) noexcept override
    {
        if (object == nullptr)
        {
            return E_POINTER;
        }
        *object = nullptr;

        if (outerUnknown != nullptr)
        {
            return CLASS_E_NOAGGREGATION;
        }

        auto* command = new (std::nothrow) ExplorerCommand(direction_, classId_);
        if (command == nullptr)
        {
            return E_OUTOFMEMORY;
        }

        const HRESULT result = command->QueryInterface(interfaceId, object);
        command->Release();
        return result;
    }

    IFACEMETHODIMP LockServer(BOOL lock) noexcept override
    {
        if (lock)
        {
            ModuleAddRef();
        }
        else
        {
            ModuleRelease();
        }
        return S_OK;
    }

private:
    ~ExplorerCommandClassFactory()
    {
        ModuleRelease();
    }

    volatile LONG referenceCount_ = 1;
    FlipDirection direction_;
    CLSID classId_;
};
} // namespace

extern "C" BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, void*)
{
    if (reason == DLL_PROCESS_ATTACH)
    {
        g_module = instance;
        DisableThreadLibraryCalls(instance);
    }
    return TRUE;
}

extern "C" STDAPI DllCanUnloadNow()
{
    return InterlockedCompareExchange(&g_dllReferenceCount, 0, 0) == 0
        ? S_OK
        : S_FALSE;
}

extern "C" STDAPI DllGetClassObject(
    REFCLSID classId,
    REFIID interfaceId,
    void** object)
{
    if (object == nullptr)
    {
        return E_POINTER;
    }
    *object = nullptr;

    FlipDirection direction;
    const CLSID* requestedClassId = nullptr;
    if (IsEqualCLSID(classId, CLSID_ImageFlipHorizontal))
    {
        direction = FlipDirection::Horizontal;
        requestedClassId = &CLSID_ImageFlipHorizontal;
    }
    else if (IsEqualCLSID(classId, CLSID_ImageFlipVertical))
    {
        direction = FlipDirection::Vertical;
        requestedClassId = &CLSID_ImageFlipVertical;
    }
    else
    {
        return CLASS_E_CLASSNOTAVAILABLE;
    }

    auto* factory = new (std::nothrow)
        ExplorerCommandClassFactory(direction, *requestedClassId);
    if (factory == nullptr)
    {
        return E_OUTOFMEMORY;
    }

    const HRESULT result = factory->QueryInterface(interfaceId, object);
    factory->Release();
    return result;
}
