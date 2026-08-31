#include "ImageFlipShellExt.h"
#include "resource.h"

#include <shobjidl_core.h>
#include <shlobj_core.h>

#include <cstdio>
#include <string>
#include <vector>

using DllGetClassObjectFunction = HRESULT(WINAPI*)(REFCLSID, REFIID, void**);
using DllCanUnloadNowFunction = HRESULT(WINAPI*)();

namespace
{
struct StateTestPaths
{
    std::wstring directory;
    std::vector<std::wstring> supportedFiles;
    std::wstring unsupportedFile;
    std::wstring imageNamedDirectory;
};

bool CreateEmptyFile(const std::wstring& path)
{
    const HANDLE file = CreateFileW(
        path.c_str(),
        GENERIC_WRITE,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr,
        CREATE_ALWAYS,
        FILE_ATTRIBUTE_NORMAL,
        nullptr);
    if (file == INVALID_HANDLE_VALUE)
    {
        std::fwprintf(stderr, L"CreateFile failed for %ls: %lu\n", path.c_str(), GetLastError());
        return false;
    }

    CloseHandle(file);
    return true;
}

bool PrepareStateTestPaths(const std::wstring& dllPath, StateTestPaths& paths)
{
    const size_t separator = dllPath.find_last_of(L"\\/");
    if (separator == std::wstring::npos)
    {
        return false;
    }

    paths.directory = dllPath.substr(0, separator) + L"\\state-smoke";
    if (!CreateDirectoryW(paths.directory.c_str(), nullptr) &&
        GetLastError() != ERROR_ALREADY_EXISTS)
    {
        std::fwprintf(stderr, L"CreateDirectory failed: %lu\n", GetLastError());
        return false;
    }

    static constexpr const wchar_t* kSupportedExtensions[] =
    {
        L"PNG",
        L"jpg",
        L"jpeg",
        L"bmp",
        L"gif",
        L"tif",
        L"tiff",
    };

    for (size_t index = 0; index < ARRAYSIZE(kSupportedExtensions); ++index)
    {
        const std::wstring path = paths.directory +
            L"\\supported-" + std::to_wstring(index) + L"." + kSupportedExtensions[index];
        if (!CreateEmptyFile(path))
        {
            return false;
        }
        paths.supportedFiles.push_back(path);
    }

    paths.unsupportedFile = paths.directory + L"\\unsupported.webp";
    if (!CreateEmptyFile(paths.unsupportedFile))
    {
        return false;
    }

    paths.imageNamedDirectory = paths.directory + L"\\folder.png";
    if (!CreateDirectoryW(paths.imageNamedDirectory.c_str(), nullptr) &&
        GetLastError() != ERROR_ALREADY_EXISTS)
    {
        std::fwprintf(stderr, L"CreateDirectory failed: %lu\n", GetLastError());
        return false;
    }

    return true;
}

void CleanupStateTestPaths(const StateTestPaths& paths) noexcept
{
    for (const std::wstring& path : paths.supportedFiles)
    {
        DeleteFileW(path.c_str());
    }
    DeleteFileW(paths.unsupportedFile.c_str());
    RemoveDirectoryW(paths.imageNamedDirectory.c_str());
    RemoveDirectoryW(paths.directory.c_str());
}

HRESULT CreateShellItemArray(
    const std::vector<std::wstring>& paths,
    IShellItemArray** itemArray)
{
    if (itemArray == nullptr)
    {
        return E_POINTER;
    }
    *itemArray = nullptr;

    if (paths.empty())
    {
        return E_INVALIDARG;
    }

    std::vector<PIDLIST_ABSOLUTE> ownedItemIds;
    std::vector<PCIDLIST_ABSOLUTE> itemIds;
    ownedItemIds.reserve(paths.size());
    itemIds.reserve(paths.size());

    HRESULT result = S_OK;
    for (const std::wstring& path : paths)
    {
        PIDLIST_ABSOLUTE itemId = nullptr;
        result = SHParseDisplayName(path.c_str(), nullptr, &itemId, 0, nullptr);
        if (FAILED(result))
        {
            break;
        }
        ownedItemIds.push_back(itemId);
        itemIds.push_back(itemId);
    }

    if (SUCCEEDED(result))
    {
        result = SHCreateShellItemArrayFromIDLists(
            static_cast<UINT>(itemIds.size()),
            itemIds.data(),
            itemArray);
    }

    for (PIDLIST_ABSOLUTE itemId : ownedItemIds)
    {
        CoTaskMemFree(itemId);
    }
    return result;
}

bool ExpectCommandState(
    IExplorerCommand* command,
    const std::vector<std::wstring>& paths,
    EXPCMDSTATE expectedState,
    const wchar_t* scenario)
{
    IShellItemArray* itemArray = nullptr;
    HRESULT result = CreateShellItemArray(paths, &itemArray);
    if (FAILED(result) || itemArray == nullptr)
    {
        std::fwprintf(
            stderr,
            L"CreateShellItemArray failed for %ls: 0x%08X\n",
            scenario,
            static_cast<unsigned>(result));
        return false;
    }

    EXPCMDSTATE actualState = ECS_DISABLED;
    result = command->GetState(itemArray, FALSE, &actualState);
    itemArray->Release();

    if (FAILED(result) || actualState != expectedState)
    {
        std::fwprintf(
            stderr,
            L"GetState failed for %ls: hr=0x%08X state=0x%08X expected=0x%08X\n",
            scenario,
            static_cast<unsigned>(result),
            static_cast<unsigned>(actualState),
            static_cast<unsigned>(expectedState));
        return false;
    }
    return true;
}

bool CheckStateFiltering(IExplorerCommand* command, const StateTestPaths& paths)
{
    EXPCMDSTATE nullSelectionState = ECS_ENABLED;
    HRESULT result = command->GetState(nullptr, FALSE, &nullSelectionState);
    bool passed = SUCCEEDED(result) && nullSelectionState == ECS_HIDDEN;
    if (!passed)
    {
        std::fwprintf(stderr, L"GetState failed for null selection.\n");
    }

    passed = ExpectCommandState(
        command,
        paths.supportedFiles,
        ECS_ENABLED,
        L"all supported extensions") && passed;

    passed = ExpectCommandState(
        command,
        {paths.unsupportedFile},
        ECS_HIDDEN,
        L"unsupported extension") && passed;

    passed = ExpectCommandState(
        command,
        {paths.supportedFiles.front(), paths.unsupportedFile},
        ECS_HIDDEN,
        L"mixed supported and unsupported") && passed;

    passed = ExpectCommandState(
        command,
        {paths.imageNamedDirectory},
        ECS_HIDDEN,
        L"directory with image extension") && passed;

    return passed;
}

bool CheckCommand(
    DllGetClassObjectFunction getClassObject,
    const CLSID& classId,
    const wchar_t* expectedTitle,
    int expectedLightIconId,
    int expectedDarkIconId,
    const StateTestPaths& stateTestPaths)
{
    IClassFactory* factory = nullptr;
    HRESULT result = getClassObject(classId, IID_IClassFactory, reinterpret_cast<void**>(&factory));
    if (FAILED(result) || factory == nullptr)
    {
        std::fwprintf(stderr, L"DllGetClassObject failed: 0x%08X\n", static_cast<unsigned>(result));
        return false;
    }

    IExplorerCommand* command = nullptr;
    result = factory->CreateInstance(
        nullptr,
        IID_IExplorerCommand,
        reinterpret_cast<void**>(&command));
    factory->Release();
    if (FAILED(result) || command == nullptr)
    {
        std::fwprintf(stderr, L"CreateInstance failed: 0x%08X\n", static_cast<unsigned>(result));
        return false;
    }

    bool passed = true;
    LPWSTR title = nullptr;
    result = command->GetTitle(nullptr, &title);
    if (FAILED(result) || title == nullptr || std::wstring(title) != expectedTitle)
    {
        std::fwprintf(stderr, L"GetTitle failed: 0x%08X\n", static_cast<unsigned>(result));
        passed = false;
    }
    CoTaskMemFree(title);

    GUID canonicalName{};
    result = command->GetCanonicalName(&canonicalName);
    if (FAILED(result) || !IsEqualGUID(canonicalName, classId))
    {
        std::fwprintf(stderr, L"GetCanonicalName failed: 0x%08X\n", static_cast<unsigned>(result));
        passed = false;
    }

    EXPCMDFLAGS flags = ECF_HASSUBCOMMANDS;
    result = command->GetFlags(&flags);
    if (FAILED(result) || flags != ECF_DEFAULT)
    {
        std::fwprintf(stderr, L"GetFlags failed: 0x%08X\n", static_cast<unsigned>(result));
        passed = false;
    }

    IEnumExplorerCommand* subCommands = reinterpret_cast<IEnumExplorerCommand*>(1);
    result = command->EnumSubCommands(&subCommands);
    if (result != E_NOTIMPL || subCommands != nullptr)
    {
        std::fwprintf(stderr, L"EnumSubCommands contract failed: 0x%08X\n", static_cast<unsigned>(result));
        passed = false;
    }

    LPWSTR iconReference = nullptr;
    result = command->GetIcon(nullptr, &iconReference);
    const std::wstring expectedLightSuffix = L",-" + std::to_wstring(expectedLightIconId);
    const std::wstring expectedDarkSuffix = L",-" + std::to_wstring(expectedDarkIconId);
    if (FAILED(result) || iconReference == nullptr)
    {
        std::fwprintf(stderr, L"GetIcon failed: 0x%08X\n", static_cast<unsigned>(result));
        passed = false;
    }
    else
    {
        const std::wstring actual(iconReference);
        const bool isLightIcon = actual.size() >= expectedLightSuffix.size() &&
            actual.compare(
                actual.size() - expectedLightSuffix.size(),
                expectedLightSuffix.size(),
                expectedLightSuffix) == 0;
        const bool isDarkIcon = actual.size() >= expectedDarkSuffix.size() &&
            actual.compare(
                actual.size() - expectedDarkSuffix.size(),
                expectedDarkSuffix.size(),
                expectedDarkSuffix) == 0;
        if (!isLightIcon && !isDarkIcon)
        {
            std::fwprintf(stderr, L"Unexpected icon reference: %ls\n", actual.c_str());
            passed = false;
        }
    }
    CoTaskMemFree(iconReference);

    passed = CheckStateFiltering(command, stateTestPaths) && passed;

    command->Release();
    return passed;
}
} // namespace

int wmain(int argc, wchar_t** argv)
{
    if (argc != 2)
    {
        std::fwprintf(stderr, L"Usage: NativeSmoke.exe ImageFlipShellExt.dll\n");
        return 2;
    }

    const HRESULT comResult = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (FAILED(comResult))
    {
        std::fwprintf(stderr, L"CoInitializeEx failed: 0x%08X\n", static_cast<unsigned>(comResult));
        return 3;
    }

    StateTestPaths stateTestPaths;
    if (!PrepareStateTestPaths(argv[1], stateTestPaths))
    {
        CoUninitialize();
        return 4;
    }

    const HMODULE module = LoadLibraryW(argv[1]);
    if (module == nullptr)
    {
        std::fwprintf(stderr, L"LoadLibrary failed: %lu\n", GetLastError());
        CleanupStateTestPaths(stateTestPaths);
        CoUninitialize();
        return 5;
    }

    const auto getClassObject = reinterpret_cast<DllGetClassObjectFunction>(
        GetProcAddress(module, "DllGetClassObject"));
    const auto canUnloadNow = reinterpret_cast<DllCanUnloadNowFunction>(
        GetProcAddress(module, "DllCanUnloadNow"));
    if (getClassObject == nullptr || canUnloadNow == nullptr)
    {
        std::fwprintf(stderr, L"Required COM exports are missing.\n");
        FreeLibrary(module);
        CleanupStateTestPaths(stateTestPaths);
        CoUninitialize();
        return 6;
    }

    const bool horizontalPassed = CheckCommand(
        getClassObject,
        CLSID_ImageFlipHorizontal,
        L"水平翻转",
        IDI_IMAGE_FLIP_HORIZONTAL_LIGHT,
        IDI_IMAGE_FLIP_HORIZONTAL_DARK,
        stateTestPaths);
    const bool verticalPassed = CheckCommand(
        getClassObject,
        CLSID_ImageFlipVertical,
        L"垂直翻转",
        IDI_IMAGE_FLIP_VERTICAL_LIGHT,
        IDI_IMAGE_FLIP_VERTICAL_DARK,
        stateTestPaths);

    HICON horizontalLightIcon = static_cast<HICON>(LoadImageW(
        module,
        MAKEINTRESOURCEW(IDI_IMAGE_FLIP_HORIZONTAL_LIGHT),
        IMAGE_ICON,
        32,
        32,
        LR_DEFAULTCOLOR));
    HICON verticalLightIcon = static_cast<HICON>(LoadImageW(
        module,
        MAKEINTRESOURCEW(IDI_IMAGE_FLIP_VERTICAL_LIGHT),
        IMAGE_ICON,
        32,
        32,
        LR_DEFAULTCOLOR));
    HICON horizontalDarkIcon = static_cast<HICON>(LoadImageW(
        module,
        MAKEINTRESOURCEW(IDI_IMAGE_FLIP_HORIZONTAL_DARK),
        IMAGE_ICON,
        32,
        32,
        LR_DEFAULTCOLOR));
    HICON verticalDarkIcon = static_cast<HICON>(LoadImageW(
        module,
        MAKEINTRESOURCEW(IDI_IMAGE_FLIP_VERTICAL_DARK),
        IMAGE_ICON,
        32,
        32,
        LR_DEFAULTCOLOR));
    const bool iconsPassed = horizontalLightIcon != nullptr &&
        verticalLightIcon != nullptr &&
        horizontalDarkIcon != nullptr &&
        verticalDarkIcon != nullptr;
    if (horizontalLightIcon != nullptr)
    {
        DestroyIcon(horizontalLightIcon);
    }
    if (verticalLightIcon != nullptr)
    {
        DestroyIcon(verticalLightIcon);
    }
    if (horizontalDarkIcon != nullptr)
    {
        DestroyIcon(horizontalDarkIcon);
    }
    if (verticalDarkIcon != nullptr)
    {
        DestroyIcon(verticalDarkIcon);
    }

    const bool unloadPassed = canUnloadNow() == S_OK;
    FreeLibrary(module);
    CleanupStateTestPaths(stateTestPaths);
    CoUninitialize();

    if (!horizontalPassed || !verticalPassed || !iconsPassed || !unloadPassed)
    {
        std::fwprintf(stderr, L"Native COM smoke test failed.\n");
        return 7;
    }

    std::wprintf(L"Native COM smoke test passed.\n");
    return 0;
}
