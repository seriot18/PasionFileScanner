$ErrorActionPreference = "Stop"
$sourcePath = "upstream/TWAIN-Samples/Twain_DS_sample01/src/CScanner_FreeImage.cpp"
$source = [System.IO.File]::ReadAllText($sourcePath)

$includeAnchor = "#include <fcntl.h>"
if (-not $source.Contains($includeAnchor)) { throw "Could not locate CScanner include anchor." }
$includeReplacement = @'
#include <fcntl.h>
#include <vector>
#include <string>
'@
$source = $source.Replace($includeAnchor, $includeReplacement.TrimEnd())

$macroAnchor = '#define kGETENV_XFERCOUNT "CAP_XFERCOUNT"'
if (-not $source.Contains($macroAnchor)) { throw "Could not locate transfer-count anchor." }
$queueCode = @'
#define kGETENV_XFERCOUNT "CAP_XFERCOUNT"

// Pasión File Scanner: selected files are fed to the TWAIN host as ADF pages.
static std::vector<std::string> g_pasionPages;
static size_t g_pasionPageIndex = 0;
static void PasionSetSelectedFilesInternal(const std::vector<std::string>& files)
{
    g_pasionPages = files;
    g_pasionPageIndex = 0;
}

static void PasionClearSelectedFilesInternal()
{
    g_pasionPages.clear();
    g_pasionPageIndex = 0;
}


#ifdef TWH_CMP_MSC
void PasionSetSelectedFiles(const std::vector<std::string>& files)
{
    PasionSetSelectedFilesInternal(files);
}

void PasionResetSelectedFiles()
{
    PasionClearSelectedFilesInternal();
}

static bool PasionSelectFiles(std::vector<std::string>& files)
{
    char buffer[65536] = { 0 };
    OPENFILENAMEA ofn;
    ZeroMemory(&ofn, sizeof(ofn));
    ofn.lStructSize = sizeof(ofn);
    // Attach the common dialog to the TWAIN host foreground window so it is not
    // created behind the scanning application.
    ofn.hwndOwner = GetActiveWindow();
    if (ofn.hwndOwner == NULL) ofn.hwndOwner = GetForegroundWindow();
    ofn.lpstrFilter = "Image files (*.jpg;*.jpeg;*.png;*.bmp;*.tif;*.tiff)\0*.jpg;*.jpeg;*.png;*.bmp;*.tif;*.tiff\0All files (*.*)\0*.*\0";
    ofn.lpstrFile = buffer;
    ofn.nMaxFile = sizeof(buffer);
    ofn.Flags = OFN_EXPLORER | OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST |
                OFN_ALLOWMULTISELECT | OFN_HIDEREADONLY | OFN_NOCHANGEDIR | OFN_ENABLESIZING;
    ofn.lpstrTitle = "Virtual File Scanner - Select documents";
    if (!GetOpenFileNameA(&ofn))
    {
        DWORD dialogError = CommDlgExtendedError();
        if (dialogError != 0)
        {
            char errorText[160];
            sprintf_s(errorText, "The Windows file dialog could not open (error %lu).", (unsigned long)dialogError);
            MessageBoxA(ofn.hwndOwner, errorText, "Virtual File Scanner", MB_OK | MB_ICONERROR);
        }
        return false;
    }

    char* p = buffer;
    std::string first = p;
    p += first.size() + 1;
    if (*p == 0)
    {
        files.push_back(first);
    }
    else
    {
        while (*p)
        {
            std::string name = p;
            files.push_back(first + "\\" + name);
            p += name.size() + 1;
        }
    }
    return !files.empty();
}
#endif
'@
$source = $source.Replace($macroAnchor, $queueCode)

$oldBlock = @'
  // get the image if it exists
  if(FALSE == FILE_EXISTS(m_szSourceImagePath))
  {
    cerr << "ds: Could not find required file: " << m_szSourceImagePath << endl;
    return false;
  }

  FREE_IMAGE_FORMAT fif = FreeImage_GetFileType(m_szSourceImagePath);
'@
$newBlock = @'
  // Open a multi-select file dialog for each batch of pages.
#ifdef TWH_CMP_MSC
  if (g_pasionPageIndex >= g_pasionPages.size())
  {
    g_pasionPages.clear();
    g_pasionPageIndex = 0;
    if (!PasionSelectFiles(g_pasionPages))
      return false;
    m_nMaxDocCount = (short)g_pasionPages.size();
    m_nDocCount = m_nMaxDocCount;
  }
  if (g_pasionPageIndex == 0)
  {
    m_nMaxDocCount = (short)g_pasionPages.size();
    m_nDocCount = m_nMaxDocCount;
  }
  const std::string selectedPath = g_pasionPages[g_pasionPageIndex++];
  strncpy_s(m_szSourceImagePath, sizeof(m_szSourceImagePath),
            selectedPath.c_str(), _TRUNCATE);
#endif

  // Load the selected image.
  if(FALSE == FILE_EXISTS(m_szSourceImagePath))
  {
    cerr << "ds: Could not find required file: " << m_szSourceImagePath << endl;
    return false;
  }

  FREE_IMAGE_FORMAT fif = FreeImage_GetFileType(m_szSourceImagePath);
  if (fif == FIF_UNKNOWN)
    fif = FreeImage_GetFIFFromFilename(m_szSourceImagePath);
'@
if (-not $source.Contains($oldBlock)) { throw "Could not locate image-loading block; upstream source changed." }
$source = $source.Replace($oldBlock, $newBlock)

if (-not $source.Contains("#include <windows.h>")) {
  $source = $source.Replace("#include <io.h>", "#include <io.h>" + [Environment]::NewLine + "#include <windows.h>" + [Environment]::NewLine + "#include <commdlg.h>")
}
# Harden image geometry and scanline copying. The upstream sample used WORD
# for FreeImage dimensions/DPM and could truncate high-resolution metadata.
$formatNormalizeAnchor = @'
  // convert all scanned images to 24 bit as a starting point, if they are less
  // then 24 bit.  This is because the scaling functions only work on 8/24/32
  // bit images.
  if(FreeImage_GetBPP(m_pDIB) < 24 )
  {
    FIBITMAP *pDib = FreeImage_ConvertTo24Bits(m_pDIB);
    FreeImage_Unload(m_pDIB);
    m_pDIB = pDib;
  }
'@
$formatNormalizeReplacement = @'
  // Normalize every decoded format to the 24-bit RGB layout required by the
  // TWAIN transfer path. In particular, PNG commonly decodes to 32-bit RGBA;
  // copying those 4-byte pixels into a 3-byte RGB transfer row shifts pixels
  // and can make the right side of the document appear clipped.
  FREE_IMAGE_FORMAT sourceFormat = FreeImage_GetFileType(m_szSourceImagePath);
  if (sourceFormat == FIF_UNKNOWN)
    sourceFormat = FreeImage_GetFIFFromFilename(m_szSourceImagePath);

  // Transparency has no representation in the current TWAIN RGB transfer.
  // Flatten transparency-capable source formats over white before removing
  // alpha so transparent paper/background areas remain visually faithful.
  if ((sourceFormat == FIF_PNG || sourceFormat == FIF_GIF ||
       sourceFormat == FIF_TIFF || sourceFormat == FIF_BMP) &&
      FreeImage_IsTransparent(m_pDIB))
  {
    RGBQUAD whiteBackground = { 255, 255, 255, 0 };
    FIBITMAP *pFlattened = FreeImage_Composite(m_pDIB, FALSE, &whiteBackground, NULL);
    if (0 == pFlattened)
      return false;
    FreeImage_Unload(m_pDIB);
    m_pDIB = pFlattened;
  }

  // JPEG normally arrives as 24-bit and remains unchanged. PNG, BMP, TIFF,
  // GIF and any other decoder output with a different bit depth are converted
  // once to the exact 24-bit RGB layout expected by TWAIN.
  if (FreeImage_GetBPP(m_pDIB) != 24)
  {
    FIBITMAP *pNormalized = FreeImage_ConvertTo24Bits(m_pDIB);
    if (0 == pNormalized)
      return false;
    FreeImage_Unload(m_pDIB);
    m_pDIB = pNormalized;
  }
'@
if (-not $source.Contains($formatNormalizeAnchor)) { throw "Could not locate original image bit-depth normalization block." }
$source = $source.Replace($formatNormalizeAnchor, $formatNormalizeReplacement)

$imagePrepAnchor = @'
  m_nSourceWidth   = FreeImage_GetWidth(m_pDIB);
  m_nSourceHeight  = FreeImage_GetHeight(m_pDIB);
  WORD res = 0;

  res = FreeImage_GetDotsPerMeterX( m_pDIB );
  WORD unNewWidth  = WORD(m_nSourceWidth /(WORD)((float)res/39.37 + 0.5)* m_fXResolution);

  res = FreeImage_GetDotsPerMeterY( m_pDIB );
  WORD unNewHeight = WORD(m_nSourceHeight/(WORD)((float)res/39.37 + 0.5)* m_fYResolution);
'@
$imagePrepReplacement = @'
  m_nSourceWidth  = FreeImage_GetWidth(m_pDIB);
  m_nSourceHeight = FreeImage_GetHeight(m_pDIB);

  // Experimental SIGAR compatibility rule:
  // For images above 5 megapixels, normalize the in-memory source resolution
  // to 300 DPI. The original file on disk is never modified. The existing
  // TWAIN rescale below then honors the host-requested transfer resolution.
  // This threshold is intentionally isolated on a test branch for validation.
  const unsigned long long sourcePixelCount =
      (unsigned long long)m_nSourceWidth * (unsigned long long)m_nSourceHeight;
  if (sourcePixelCount > 5000000ULL)
  {
    const unsigned int sigarDpm300 = 11811; // 300 DPI * 39.37007874
    FreeImage_SetDotsPerMeterX(m_pDIB, sigarDpm300);
    FreeImage_SetDotsPerMeterY(m_pDIB, sigarDpm300);
  }

  // FreeImage returns dots-per-meter as an unsigned integer. Keep the full
  // value and use floating-point DPI math; WORD intermediates can overflow
  // for high-resolution JPEG metadata. If DPI metadata is absent/invalid,
  // preserve the original pixel dimensions instead of dividing by zero.
  const unsigned int dpmX = FreeImage_GetDotsPerMeterX(m_pDIB);
  const unsigned int dpmY = FreeImage_GetDotsPerMeterY(m_pDIB);
  const double sourceDpiX = dpmX ? ((double)dpmX / 39.37007874015748) : (double)m_fXResolution;
  const double sourceDpiY = dpmY ? ((double)dpmY / 39.37007874015748) : (double)m_fYResolution;
  DWORD newWidth = m_nSourceWidth;
  DWORD newHeight = m_nSourceHeight;

  if (m_fXResolution > 0.0f && sourceDpiX > 0.0)
    newWidth = (DWORD)(((double)m_nSourceWidth * (double)m_fXResolution / sourceDpiX) + 0.5);
  if (m_fYResolution > 0.0f && sourceDpiY > 0.0)
    newHeight = (DWORD)(((double)m_nSourceHeight * (double)m_fYResolution / sourceDpiY) + 0.5);

  if (newWidth == 0 || newHeight == 0 || newWidth > 0x7fffffffUL || newHeight > 0x7fffffffUL)
    return false;
'@;
if (-not $source.Contains($imagePrepAnchor)) { throw "Could not locate image DPI/dimension calculation block." }
$source = $source.Replace($imagePrepAnchor, $imagePrepReplacement)

$scanlineAnchor = @'
      memcpy( pTransferBuffer, pBits+m_nRowOffset, MIN(m_nDestBytesPerRow, FreeImage_GetLine(m_pDIB)) );

      // Check to see if the result image width is wider than what we have.
      // If it is wider fill it in with 0es
      if(m_nDestBytesPerRow > FreeImage_GetLine(m_pDIB))
      {
        memset( pTransferBuffer+FreeImage_GetLine(m_pDIB), 0, m_nDestBytesPerRow - FreeImage_GetLine(m_pDIB) );
      }
'@
$scanlineReplacement = @'
      // Account for the left-edge byte offset before copying. The old code
      // compared against the full pitch after applying the offset, which could
      // read beyond the end of a scanline for cropped frames.
      const DWORD lineBytes = FreeImage_GetLine(m_pDIB);
      const DWORD availableBytes = (lineBytes > m_nRowOffset) ? (lineBytes - m_nRowOffset) : 0;
      const DWORD bytesToCopy = MIN(m_nDestBytesPerRow, availableBytes);
      if (bytesToCopy > 0)
        memcpy(pTransferBuffer, pBits + m_nRowOffset, bytesToCopy);
      if (m_nDestBytesPerRow > bytesToCopy)
        memset(pTransferBuffer + bytesToCopy, 0, m_nDestBytesPerRow - bytesToCopy);
'@;
if (-not $source.Contains($scanlineAnchor)) { throw "Could not locate scanline copy block." }
$source = $source.Replace($scanlineAnchor, $scanlineReplacement)

# Replace the rescale call's legacy bilinear filter with bicubic interpolation.
$source = $source.Replace('pDib = FreeImage_Rescale( m_pDIB, unNewWidth, unNewHeight, FILTER_BILINEAR);','pDib = FreeImage_Rescale(m_pDIB, (int)newWidth, (int)newHeight, FILTER_BICUBIC);')
$source = $source.Replace('<< unNewWidth << " x " << unNewHeight', '<< newWidth << " x " << newHeight')

# Widen internal counters/dimensions so images are not silently truncated at 16 bits.
$headerPath = "upstream/TWAIN-Samples/Twain_DS_sample01/src/CScanner_FreeImage.h"
$header = [System.IO.File]::ReadAllText($headerPath)
$header = $header.Replace('  WORD              m_nScanLine;', '  DWORD             m_nScanLine;')
$header = $header.Replace('  WORD              m_nSourceWidth;', '  DWORD             m_nSourceWidth;')
$header = $header.Replace('  WORD              m_nSourceHeight;', '  DWORD             m_nSourceHeight;')
[System.IO.File]::WriteAllText($headerPath, $header, [System.Text.Encoding]::UTF8)

# Match the widened scanline counters in the implementation.
$source = $source.Replace('  WORD    nRow      = 0;', '  DWORD   nRow      = 0;')
$source = $source.Replace('  WORD    nMaxRows  = (WORD)(dwRead / m_nDestBytesPerRow);', '  DWORD   nMaxRows  = dwRead / m_nDestBytesPerRow;')
[System.IO.File]::WriteAllText($sourcePath, $source, [System.Text.Encoding]::UTF8)
Write-Host "Hardened image DPI, dimensions, and scanline transfer."

[System.IO.File]::WriteAllText($sourcePath, $source, [System.Text.Encoding]::UTF8)
Write-Host "Patched TWAIN source with multi-file picker."

$projectPath = "upstream/TWAIN-Samples/Twain_DS_sample01/visual_studio/TWAINDS_VS2017.vcxproj"
$project = [System.IO.File]::ReadAllText($projectPath)
$project = $project.Replace("User32.lib;", "User32.lib;comdlg32.lib;Shell32.lib;Ole32.lib;Gdiplus.lib;")
$project = $project.Replace("user32.lib;", "user32.lib;comdlg32.lib;shell32.lib;ole32.lib;gdiplus.lib;")
[System.IO.File]::WriteAllText($projectPath, $project, [System.Text.Encoding]::UTF8)
Write-Host "Added common-dialog library dependency."

$identityPath = "upstream/TWAIN-Samples/Twain_DS_sample01/src/CTWAINDS_FreeImage.cpp"
$identity = [System.IO.File]::ReadAllText($identityPath)
$identity = $identity.Replace('"TWAIN Working Group"', '"Pasion Cristiana"')
$identity = $identity.Replace('"Software Scan"', '"Virtual File Scanner"')
$identity = $identity.Replace('"TWAIN2 Software Scanner"', '"Virtual File Scanner"')
[System.IO.File]::WriteAllText($identityPath, $identity, [System.Text.Encoding]::UTF8)
Write-Host "Set TWAIN identity to Pasion File Scanner."


# Replace the Qt UI factory with a native Win32 configuration window.
$uiPath = "upstream/TWAIN-Samples/Twain_DS_sample01/src/PasionWin32UI.cpp"
$uiCode = @'
#include "CommonDS.h"
#include "CTWAINDS_FreeImage.h"
#include "TWAIN_UI.h"
#include <windows.h>
#include <commdlg.h>
#include <vector>
#include <string>
#include <shobjidl.h>
#include <shlobj.h>
#include <gdiplus.h>

extern void PasionSetSelectedFiles(const std::vector<std::string>& files);
extern void PasionResetSelectedFiles();

// Append-only lifecycle trace. Try the process TEMP folder and a dedicated
// per-user AppData folder; also emit to the debugger so a failed disk write is
// not completely silent.
static void PasionWriteLifecycleLog(const char* path, const char* line, DWORD length) {
    HANDLE file = CreateFileA(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                              NULL, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (file == INVALID_HANDLE_VALUE) {
        char errorLine[384] = {0};
        sprintf_s(errorLine, "VirtualFileScanner log open failed (%lu): %s\r\n",
                  (unsigned long)GetLastError(), path);
        OutputDebugStringA(errorLine);
        return;
    }
    DWORD written = 0;
    WriteFile(file, line, length, &written, NULL);
    CloseHandle(file);
}
void PasionLifecycleLog(const char* eventName) {
    SYSTEMTIME now; GetLocalTime(&now);
    char line[512] = {0};
    int length = sprintf_s(line, "%04u-%02u-%02u %02u:%02u:%02u.%03u pid=%lu tid=%lu %s\r\n",
        now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute, now.wSecond,
        now.wMilliseconds, GetCurrentProcessId(), GetCurrentThreadId(), eventName);
    if (length <= 0) return;
    OutputDebugStringA(line);

    char path[MAX_PATH] = {0};
    DWORD tempLength = GetTempPathA(MAX_PATH - 64, path);
    if (tempLength > 0 && tempLength < MAX_PATH - 64) {
        strcat_s(path, MAX_PATH, "VirtualFileScanner-lifecycle.log");
        PasionWriteLifecycleLog(path, line, (DWORD)length);
    }

    char localAppData[MAX_PATH] = {0};
    if (SUCCEEDED(SHGetFolderPathA(NULL, CSIDL_LOCAL_APPDATA | CSIDL_FLAG_CREATE,
                                   NULL, SHGFP_TYPE_CURRENT, localAppData))) {
        char folder[MAX_PATH] = {0};
        strcpy_s(folder, MAX_PATH, localAppData);
        strcat_s(folder, MAX_PATH, "\\VirtualFileScanner");
        if (CreateDirectoryA(folder, NULL) || GetLastError() == ERROR_ALREADY_EXISTS) {
            char appDataPath[MAX_PATH] = {0};
            strcpy_s(appDataPath, MAX_PATH, folder);
            strcat_s(appDataPath, MAX_PATH, "\\VirtualFileScanner-lifecycle.log");
            PasionWriteLifecycleLog(appDataPath, line, (DWORD)length);
        }
    }
}

class PasionNativeUI : public CTWAIN_UI {
    HWND m_w, m_list, m_preview;
    HBITMAP m_previewBitmap;
    bool m_destroying;
    bool m_closeNotified;
    std::vector<std::string> m_files;
    enum { ADD=101, REMOVE=102, PREVIEW=103, IMPORT=104, EXIT=105, LIST=106 };
    static LRESULT CALLBACK ListProc(HWND h, UINT msg, WPARAM wp, LPARAM lp) {
        PasionNativeUI* p=(PasionNativeUI*)GetWindowLongPtr(h,GWLP_USERDATA);
        if(p && msg==WM_KEYDOWN) {
            if(wp==VK_RETURN) { p->Preview(); return 0; }
            if(wp==VK_DELETE) { p->RemoveFile(); return 0; }
        }
        WNDPROC old=(WNDPROC)GetPropA(h,"VirtualFileScanner.ListProc");
        return old ? CallWindowProc(old,h,msg,wp,lp) : DefWindowProc(h,msg,wp,lp);
    }
    static LRESULT CALLBACK WndProc(HWND h, UINT msg, WPARAM wp, LPARAM lp) {
        PasionNativeUI* p=(PasionNativeUI*)GetWindowLongPtr(h,GWLP_USERDATA);
        if(msg==WM_NCCREATE) {
            p=(PasionNativeUI*)((CREATESTRUCT*)lp)->lpCreateParams;
            SetWindowLongPtr(h,GWLP_USERDATA,(LONG_PTR)p);
        }
        if(!p) return DefWindowProc(h,msg,wp,lp);
        if(msg==WM_COMMAND) {
            // Refresh the preview when the current selection changes.
            if(LOWORD(wp)==LIST && HIWORD(wp)==LBN_SELCHANGE) { p->Preview(); return 0; }
            if(LOWORD(wp)==LIST && HIWORD(wp)==LBN_DBLCLK) { p->Preview(); return 0; }
            switch(LOWORD(wp)) {
            case ADD: p->AddFiles(); return 0;
            case REMOVE: p->RemoveFile(); return 0;
            case PREVIEW: p->Preview(); return 0;
            case IMPORT:
                if(!p->m_files.empty()) {
                    PasionSetSelectedFiles(p->m_files);
                    if(p->m_pDS->StartScanning()) p->m_pDS->DoXferReadyEvent();
                } else p->AddFiles();
                return 0;
            case EXIT:
                // Hide before notifying the host: the TWAIN close callback may
                // synchronously destroy this UI object.
                ShowWindow(h,SW_HIDE);
                if (!p->m_closeNotified) { p->m_closeNotified = true; PasionLifecycleLog("UI.Exit.callback.begin"); p->m_pDS->DoCloseDSOkEvent(); }
                return 0;
            }
        }
        if(msg==WM_CLOSE) {
            ShowWindow(h,SW_HIDE);
            if (!p->m_closeNotified) { p->m_closeNotified = true; PasionLifecycleLog("UI.WM_CLOSE.callback.begin"); p->m_pDS->DoCloseDSRequestEvent(); }
            return 0;
        }
        if(msg==WM_NCDESTROY) {
            SetWindowLongPtr(h,GWLP_USERDATA,0);
            return DefWindowProc(h,msg,wp,lp);
        }
        return DefWindowProc(h,msg,wp,lp);
    }
    void AddFiles() {
        char b[65536]={0}; OPENFILENAMEA o={0}; o.lStructSize=sizeof(o); o.hwndOwner=m_w;
        o.lpstrFilter="Images and PDF (*.jpg;*.jpeg;*.png;*.bmp;*.tif;*.tiff;*.pdf)\0*.jpg;*.jpeg;*.png;*.bmp;*.tif;*.tiff;*.pdf\0All files\0*.*\0";
        o.lpstrFile=b; o.nMaxFile=sizeof(b); o.Flags=OFN_EXPLORER|OFN_FILEMUSTEXIST|OFN_ALLOWMULTISELECT|OFN_NOCHANGEDIR;
        o.lpstrTitle="Agregar documentos";
        if(!GetOpenFileNameA(&o)) return;
        char* q=b; std::string dir=q; q+=dir.size()+1;
        if(!*q) m_files.push_back(dir);
        else while(*q) { std::string n=q; m_files.push_back(dir+"\\"+n); q+=n.size()+1; }
        Refresh();
    }
    void Refresh() {
        SendMessage(m_list,LB_RESETCONTENT,0,0);
        for(size_t i=0;i<m_files.size();++i) {
            const char* n=strrchr(m_files[i].c_str(),'\\');
            SendMessageA(m_list,LB_ADDSTRING,0,(LPARAM)(n?n+1:m_files[i].c_str()));
        }
        PasionSetSelectedFiles(m_files);
    }
    void RemoveFile() {
        int i=(int)SendMessage(m_list,LB_GETCURSEL,0,0);
        if(i<0 || i>=(int)m_files.size()) return;
        m_files.erase(m_files.begin()+i);
        Refresh();
        if(m_files.empty()) {
            HBITMAP old=(HBITMAP)SendMessage(m_preview,STM_SETIMAGE,IMAGE_BITMAP,0);
            if(old) DeleteObject(old);
            m_previewBitmap=NULL;
            LONG_PTR style=GetWindowLongPtr(m_preview,GWL_STYLE);
            SetWindowLongPtr(m_preview,GWL_STYLE,(style&~SS_TYPEMASK)|SS_CENTER);
            SetWindowTextA(m_preview,"No hay documentos en la lista.");
            InvalidateRect(m_preview,NULL,TRUE);
            return;
        }
        int next=(i<(int)m_files.size())?i:(int)m_files.size()-1;
        SendMessage(m_list,LB_SETCURSEL,next,0);
        Preview();
    }
    void Preview() {
        int i=(int)SendMessage(m_list,LB_GETCURSEL,0,0);
        if(i<0 || i>=(int)m_files.size()) return;

        // Clear the previous bitmap and switch the STATIC control to text mode
        // while decoding, so errors are visible to the user.
        HBITMAP previous=(HBITMAP)SendMessage(m_preview,STM_SETIMAGE,IMAGE_BITMAP,0);
        if(previous) DeleteObject(previous);
        m_previewBitmap=NULL;
        LONG_PTR style=GetWindowLongPtr(m_preview,GWL_STYLE);
        SetWindowLongPtr(m_preview,GWL_STYLE,(style&~SS_TYPEMASK)|SS_CENTER);
        SetWindowTextA(m_preview,"Generando vista previa...");

        int needed=MultiByteToWideChar(CP_ACP,0,m_files[i].c_str(),-1,NULL,0);
        if(needed<=0) {
            SetWindowTextA(m_preview,"No se pudo leer la ruta del documento.");
            return;
        }
        std::vector<wchar_t> path((size_t)needed);
        MultiByteToWideChar(CP_ACP,0,m_files[i].c_str(),-1,path.data(),needed);

        HBITMAP bitmap=NULL;
        // Decode raster images directly with GDI+. This avoids depending on
        // Windows Explorer thumbnail cache/providers for JPG, PNG, BMP, GIF and TIFF.
        Gdiplus::GdiplusStartupInput gdiplusInput;
        ULONG_PTR gdiplusToken=0;
        if(Gdiplus::GdiplusStartup(&gdiplusToken,&gdiplusInput,NULL)==Gdiplus::Ok) {
            {
                Gdiplus::Bitmap source(path.data());
                if(source.GetLastStatus()==Gdiplus::Ok && source.GetWidth()>0 && source.GetHeight()>0) {
                    Gdiplus::Bitmap canvas(420,380,PixelFormat32bppARGB);
                    if(canvas.GetLastStatus()==Gdiplus::Ok) {
                        Gdiplus::Graphics graphics(&canvas);
                        graphics.Clear(Gdiplus::Color(255,255,255,255));
                        graphics.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
                        double sx=420.0/(double)source.GetWidth();
                        double sy=380.0/(double)source.GetHeight();
                        double scale=(sx<sy)?sx:sy;
                        INT width=(INT)(source.GetWidth()*scale);
                        INT height=(INT)(source.GetHeight()*scale);
                        INT x=(420-width)/2;
                        INT y=(380-height)/2;
                        if(graphics.DrawImage(&source,x,y,width,height)==Gdiplus::Ok)
                            canvas.GetHBITMAP(Gdiplus::Color(255,255,255,255),&bitmap);
                    }
                }
            }
            Gdiplus::GdiplusShutdown(gdiplusToken);
        }

        // PDF files (and unsupported raster formats) can use the Windows Shell
        // image factory. Unlike THUMBNAILONLY, RESIZETOFIT also permits a file icon
        // when the machine has no registered PDF thumbnail provider.
        if(!bitmap) {
            HRESULT comHr=CoInitializeEx(NULL,COINIT_APARTMENTTHREADED);
            bool uninitCom=SUCCEEDED(comHr);
            IShellItem* item=NULL;
            IShellItemImageFactory* factory=NULL;
            HRESULT hr=SHCreateItemFromParsingName(path.data(),NULL,IID_PPV_ARGS(&item));
            if(SUCCEEDED(hr)) hr=item->QueryInterface(IID_PPV_ARGS(&factory));
            if(SUCCEEDED(hr)) {
                SIZE size={420,380};
                hr=factory->GetImage(size,SIIGBF_RESIZETOFIT,&bitmap);
            }
            if(factory) factory->Release();
            if(item) item->Release();
            if(uninitCom) CoUninitialize();
        }

        if(!bitmap) {
            SetWindowTextA(m_preview,"No se pudo generar la vista previa de este archivo.");
            return;
        }
        style=GetWindowLongPtr(m_preview,GWL_STYLE);
        SetWindowLongPtr(m_preview,GWL_STYLE,(style&~SS_TYPEMASK)|SS_BITMAP);
        SetWindowTextA(m_preview,"");
        HBITMAP old=(HBITMAP)SendMessage(m_preview,STM_SETIMAGE,IMAGE_BITMAP,(LPARAM)bitmap);
        if(old) DeleteObject(old);
        m_previewBitmap=bitmap;
        InvalidateRect(m_preview,NULL,TRUE);
        UpdateWindow(m_preview);
    }
    void CleanupWindow() {
        if (m_destroying) return;
        m_destroying = true;
        PasionLifecycleLog("CleanupWindow.begin");
        // Restore the LISTBOX procedure and remove every subclass property
        // before the control or its owning window is destroyed.
        if (m_list && IsWindow(m_list)) {
            WNDPROC old = (WNDPROC)GetPropA(m_list, "VirtualFileScanner.ListProc");
            if (old) SetWindowLongPtr(m_list, GWLP_WNDPROC, (LONG_PTR)old);
            RemovePropA(m_list, "VirtualFileScanner.ListProc");
            SetWindowLongPtr(m_list, GWLP_USERDATA, 0);
        }
        if (m_previewBitmap) {
            DeleteObject(m_previewBitmap);
            m_previewBitmap = NULL;
        }
        if (m_w && IsWindow(m_w)) {
            SetWindowLongPtr(m_w, GWLP_USERDATA, 0);
            DestroyWindow(m_w);
        }
        m_w = NULL; m_list = NULL; m_preview = NULL;
        PasionLifecycleLog("CleanupWindow.end");
    }
    void Button(const char* t,int id,int x,int w) {
        CreateWindowA("BUTTON",t,WS_CHILD|WS_VISIBLE|BS_PUSHBUTTON,x,535,w,32,m_w,(HMENU)(INT_PTR)id,GetModuleHandle(NULL),NULL);
    }
public:
    PasionNativeUI(CTWAINDS_FreeImage* d):CTWAIN_UI(d),m_w(NULL),m_list(NULL),m_preview(NULL),m_previewBitmap(NULL),m_destroying(false),m_closeNotified(false) { PasionLifecycleLog("PasionNativeUI.ctor"); }
    ~PasionNativeUI() {
        PasionLifecycleLog("PasionNativeUI.dtor.begin");
        CleanupWindow();
        PasionLifecycleLog("PasionNativeUI.dtor.end");
    }
    TW_INT16 DisplayTWAINGUI(TW_USERINTERFACE d,bool setup,bool indicators) {
        if(m_w && !IsWindow(m_w)) { m_w=NULL; m_list=NULL; m_preview=NULL; }
        m_destroying = false;
        m_closeNotified = false;
        PasionLifecycleLog("DisplayTWAINGUI");
        CTWAIN_UI::DisplayTWAINGUI(d,setup,indicators);
        static const char* name="VirtualFileScannerWindow";
        static bool reg=false;
        if(!reg) { WNDCLASSA c={0}; c.lpfnWndProc=WndProc; c.hInstance=GetModuleHandle(NULL); c.hCursor=LoadCursor(NULL,IDC_ARROW); c.hbrBackground=(HBRUSH)(COLOR_BTNFACE+1); c.lpszClassName=name; if(!RegisterClassA(&c)&&GetLastError()!=ERROR_CLASS_ALREADY_EXISTS) return TWRC_FAILURE; reg=true; }
        if(!m_w) {
            m_w=CreateWindowExA(WS_EX_DLGMODALFRAME,name,"Virtual File Scanner - Configuración",WS_OVERLAPPED|WS_CAPTION|WS_SYSMENU|WS_MINIMIZEBOX,CW_USEDEFAULT,CW_USEDEFAULT,900,620,(HWND)d.hParent,NULL,GetModuleHandle(NULL),this);
            if(!m_w) return TWRC_FAILURE;
            CreateWindowA("STATIC","Perfil: Predeterminado     |     Origen: Archivos locales",WS_CHILD|WS_VISIBLE,20,16,840,28,m_w,NULL,GetModuleHandle(NULL),NULL);
            CreateWindowA("STATIC","Documentos para importar",WS_CHILD|WS_VISIBLE,20,55,330,22,m_w,NULL,GetModuleHandle(NULL),NULL);
            m_list=CreateWindowExA(WS_EX_CLIENTEDGE,"LISTBOX","",WS_CHILD|WS_VISIBLE|LBS_NOTIFY|WS_VSCROLL|WS_TABSTOP,20,82,330,400,m_w,(HMENU)(INT_PTR)LIST,GetModuleHandle(NULL),NULL);
            if(m_list) {
                SetPropA(m_list,"VirtualFileScanner.ListProc",(HANDLE)SetWindowLongPtr(m_list,GWLP_WNDPROC,(LONG_PTR)ListProc));
                SetWindowLongPtr(m_list,GWLP_USERDATA,(LONG_PTR)this);
            }
            CreateWindowA("STATIC","Vista previa",WS_CHILD|WS_VISIBLE,375,55,450,22,m_w,NULL,GetModuleHandle(NULL),NULL);
            m_preview=CreateWindowExA(WS_EX_CLIENTEDGE,"STATIC","Seleccione un documento y pulse Vista previa.",WS_CHILD|WS_VISIBLE|SS_BITMAP|SS_CENTER,375,82,450,400,m_w,NULL,GetModuleHandle(NULL),NULL);
            CreateWindowA("STATIC","Importación de imágenes y documentos locales: JPG, JPEG, PNG, BMP y TIFF.",WS_CHILD|WS_VISIBLE,20,495,820,25,m_w,NULL,GetModuleHandle(NULL),NULL);
            Button("Agregar archivos...",ADD,20,145); Button("Quitar",REMOVE,175,90); Button("Vista previa",PREVIEW,375,120); Button("Importar",IMPORT,625,100); Button("Salir",EXIT,740,100);
        }
        ShowWindow(m_w,SW_SHOW); SetForegroundWindow(m_w); UpdateWindow(m_w); return TWRC_SUCCESS;
    }
    void DestroyTWAINGUI() {
        PasionLifecycleLog("DestroyTWAINGUI.enter");
        CTWAIN_UI::DestroyTWAINGUI();
        CleanupWindow();
        m_files.clear();
        PasionResetSelectedFiles();
        PasionLifecycleLog("DestroyTWAINGUI.exit");
    }
};
CTWAIN_UI* CreateUI(CTWAINDS_FreeImage* p) { return new PasionNativeUI(p); }
void DestroyUI(CTWAIN_UI* p) { delete p; }
'@
[System.IO.File]::WriteAllText($uiPath,$uiCode,[System.Text.UTF8Encoding]::new($true))

# Remove all Qt compilation units, generated moc/resource files and Qt headers.
[xml]$projXml = [System.IO.File]::ReadAllText($projectPath)
$nodes = @($projXml.SelectNodes("//*[local-name()='ClCompile' or local-name()='ClInclude' or local-name()='CustomBuild']"))
foreach ($node in $nodes) {
    $include = $node.GetAttribute("Include")
    if ($node.LocalName -eq 'CustomBuild' -or $include -match 'Qt_|QT_UI|GeneratedFiles|qtresources') {
        [void]$node.ParentNode.RemoveChild($node)
    }
}
# Register the small native UI factory.
$ns = New-Object System.Xml.XmlNamespaceManager($projXml.NameTable)
$ns.AddNamespace("m", "http://schemas.microsoft.com/developer/msbuild/2003")
$compileGroup = $projXml.SelectSingleNode("//m:ItemGroup[m:ClCompile]", $ns)
$newCompile = $projXml.CreateElement("ClCompile", $projXml.DocumentElement.NamespaceURI)
$newCompile.SetAttribute("Include", "..\src\PasionWin32UI.cpp")
[void]$compileGroup.AppendChild($newCompile)

# Remove Qt paths and libraries through the XML DOM. Do not regex-edit the
# serialized project: the upstream vcxproj contains long event elements, and
# deleting a matching line can remove XML closing tags.
# The upstream project still has Qt-based pre/post-build commands (including windeployqt).
# Remove those legacy commands; the workflow stages the compiled TWAIN DLL itself.
$eventNodes = @($projXml.SelectNodes("//*[local-name()='PreBuildEvent' or local-name()='PostBuildEvent']"))
foreach ($eventNode in $eventNodes) {
    $eventNode.InnerText = ""
}

$propertyNodes = @($projXml.SelectNodes("//*[local-name()='AdditionalIncludeDirectories' or local-name()='AdditionalDependencies' or local-name()='AdditionalLibraryDirectories']"))
foreach ($propertyNode in $propertyNodes) {
    $value = $propertyNode.InnerText
    $value = $value -replace '\\$\(QTDIR\)\\include\\QtCore;?', ''
    $value = $value -replace '\\$\(QTDIR\)\\include\\QtGui;?', ''
    $value = $value -replace '\\$\(QTDIR\)\\include;?', ''
    $value = $value -replace '\\$\(QTDIR\)\\\.\.\\msvc2015\\lib;?', ''
    $value = $value -replace '\\$\(QTDIR\)\\lib;?', ''
    $value = $value -replace '(?i)(qtmaind?\.lib;|Qt5Cored?\.lib;|Qt5Guid?\.lib;|Qt5Widgetsd?\.lib;)', ''
    $propertyNode.InnerText = $value
}
$settings = New-Object System.Xml.XmlWriterSettings
$settings.Encoding = New-Object System.Text.UTF8Encoding($false)
$settings.Indent = $true
$writer = [System.Xml.XmlWriter]::Create($projectPath, $settings)
try { $projXml.Save($writer) } finally { $writer.Dispose() }

Write-Host "Removed Qt from the TWAIN data source; using the native Windows UI base."

# The upstream framework-independent UI is intentionally empty. In ShowUI=TRUE
# mode it previously returned success without displaying anything or notifying
# the host. Use the native file picker for both TWAIN UI modes, then signal
# transfer-ready so the host can receive the selected document.
$dsPath = "upstream/TWAIN-Samples/Twain_DS_sample01/src/CTWAINDS_FreeImage.cpp"
$dsSource = [System.IO.File]::ReadAllText($dsPath)
$dsSource = $dsSource.Replace('#include "CTWAINDS_FreeImage.h"', '#include "CTWAINDS_FreeImage.h"' + [Environment]::NewLine + '#include <vector>' + [Environment]::NewLine + 'extern void PasionResetSelectedFiles();')
$nl = [Environment]::NewLine
$openAnchor = "  // store the pointer of the originating scan requestor." + $nl + "  m_App = *_pOrigin;"
if (-not $dsSource.Contains($openAnchor)) { throw "Could not locate openDS session anchor." }
$dsSource = $dsSource.Replace($openAnchor, "  // Reset per-session file state before accepting a new host connection." + $nl + "  PasionResetSelectedFiles();" + $nl + $nl + $openAnchor)
$closeAnchor = "  memset(&m_App, 0, sizeof(m_App));" + $nl + "  return TWRC_SUCCESS;"
if (-not $dsSource.Contains($closeAnchor)) { throw "Could not locate closeDS session anchor." }
$dsSource = $dsSource.Replace($closeAnchor, "  PasionResetSelectedFiles();" + $nl + $closeAnchor)
$showUiAnchor = "if(FALSE == _pData->ShowUI)"
if (-not $dsSource.Contains($showUiAnchor)) { throw "Could not locate TWAIN ShowUI branch." }
$dsSource = $dsSource.Replace($showUiAnchor, "if(FALSE == _pData->ShowUI)")
$transferReadyBlock = @'
    if(! DoXferReadyEvent())
    {
      m_CurrentState = dsState_Open;
      setConditionCode(TWCC_SEQERROR);
      return TWRC_FAILURE;
    }
  }
  CTWAINContainerBool *pbCap = dynamic_cast<CTWAINContainerBool*>(findCapability(CAP_INDICATORS));
'@
$transferReadyReplacement = @'
    if(! DoXferReadyEvent())
    {
      m_CurrentState = dsState_Open;
      setConditionCode(TWCC_SEQERROR);
      return TWRC_FAILURE;
    }
  }
  CTWAINContainerBool *pbCap = dynamic_cast<CTWAINContainerBool*>(findCapability(CAP_INDICATORS));
'@
if (-not $dsSource.Contains($transferReadyBlock)) { throw "Could not locate transfer-ready completion block." }
$dsSource = $dsSource.Replace($transferReadyBlock, $transferReadyReplacement)

# Instrument the TWAIN state transitions which bracket MSG_DISABLEDS and
# subsequent MSG_CLOSEDS / data-source unload. This is diagnostic-only.
$dsSource = $dsSource.Replace('extern void PasionResetSelectedFiles();', 'extern void PasionResetSelectedFiles();' + $nl + 'extern void PasionLifecycleLog(const char* eventName);')

$dsSource = $dsSource.Replace('CTWAINDS_FreeImage::~CTWAINDS_FreeImage()' + $nl + '{', 'CTWAINDS_FreeImage::~CTWAINDS_FreeImage()' + $nl + '{' + $nl + '  PasionLifecycleLog("DS.destructor.begin");')
$dsSource = $dsSource.Replace('    m_pICAP_FRAMES = 0;' + $nl + '  }' + $nl + '  return;' + $nl + '}', '    m_pICAP_FRAMES = 0;' + $nl + '  }' + $nl + '  PasionLifecycleLog("DS.destructor.end");' + $nl + '  return;' + $nl + '}')

$dsSource = $dsSource.Replace('TW_INT16 CTWAINDS_FreeImage::openDS(pTW_IDENTITY  _pOrigin)' + $nl + '{', 'TW_INT16 CTWAINDS_FreeImage::openDS(pTW_IDENTITY  _pOrigin)' + $nl + '{' + $nl + '  PasionLifecycleLog("DS.openDS.enter");')
$dsSource = $dsSource.Replace('  m_App = *_pOrigin;' + $nl + $nl + '  m_DocumentNumber = 0;', '  m_App = *_pOrigin;' + $nl + '  PasionLifecycleLog("DS.openDS.session-established");' + $nl + $nl + '  m_DocumentNumber = 0;')
$dsSource = $dsSource.Replace('  return ret;' + $nl + '}' + $nl + $nl + '//////////////////////////////////////////////////////////////////////////////' + $nl + 'TW_INT16 CTWAINDS_FreeImage::closeDS()', '  PasionLifecycleLog("DS.openDS.exit");' + $nl + '  return ret;' + $nl + '}' + $nl + $nl + '//////////////////////////////////////////////////////////////////////////////' + $nl + 'TW_INT16 CTWAINDS_FreeImage::closeDS()')

$dsSource = $dsSource.Replace('TW_INT16 CTWAINDS_FreeImage::closeDS()' + $nl + '{', 'TW_INT16 CTWAINDS_FreeImage::closeDS()' + $nl + '{' + $nl + '  PasionLifecycleLog("DS.closeDS.enter");')
$dsSource = $dsSource.Replace('  memset(&m_App, 0, sizeof(m_App));' + $nl + '  return TWRC_SUCCESS;', '  memset(&m_App, 0, sizeof(m_App));' + $nl + '  PasionLifecycleLog("DS.closeDS.session-cleared");' + $nl + '  return TWRC_SUCCESS;')

$dsSource = $dsSource.Replace('TW_INT16 CTWAINDS_FreeImage::enableDS(pTW_USERINTERFACE _pData)' + $nl + '{', 'TW_INT16 CTWAINDS_FreeImage::enableDS(pTW_USERINTERFACE _pData)' + $nl + '{' + $nl + '  PasionLifecycleLog("DS.enableDS.enter");')
$dsSource = $dsSource.Replace('  if(m_pGUI->DisplayTWAINGUI(*_pData,false,bIndicators)!=TWRC_SUCCESS)', '  PasionLifecycleLog("DS.enableDS.before-display-ui");' + $nl + '  if(m_pGUI->DisplayTWAINGUI(*_pData,false,bIndicators)!=TWRC_SUCCESS)')
$dsSource = $dsSource.Replace('  return TWRC_SUCCESS;' + $nl + '}' + $nl + '//////////////////////////////////////////////////////////////////////////////' + $nl + 'TW_INT16 CTWAINDS_FreeImage::enableDSOnly', '  PasionLifecycleLog("DS.enableDS.exit");' + $nl + '  return TWRC_SUCCESS;' + $nl + '}' + $nl + '//////////////////////////////////////////////////////////////////////////////' + $nl + 'TW_INT16 CTWAINDS_FreeImage::enableDSOnly')

$dsSource = $dsSource.Replace('TW_INT16 CTWAINDS_FreeImage::enableDSOnly(pTW_USERINTERFACE _pData)' + $nl + '{', 'TW_INT16 CTWAINDS_FreeImage::enableDSOnly(pTW_USERINTERFACE _pData)' + $nl + '{' + $nl + '  PasionLifecycleLog("DS.enableDSOnly.enter");')
$dsSource = $dsSource.Replace('  if(m_pGUI->DisplayTWAINGUI(*_pData,true,false)!=TWRC_SUCCESS)', '  PasionLifecycleLog("DS.enableDSOnly.before-display-ui");' + $nl + '  if(m_pGUI->DisplayTWAINGUI(*_pData,true,false)!=TWRC_SUCCESS)')

$dsSource = $dsSource.Replace('TW_INT16 CTWAINDS_FreeImage::disableDS(pTW_USERINTERFACE _pData)' + $nl + '{', 'TW_INT16 CTWAINDS_FreeImage::disableDS(pTW_USERINTERFACE _pData)' + $nl + '{' + $nl + '  PasionLifecycleLog("DS.disableDS.MSG_DISABLEDS.enter");')
$dsSource = $dsSource.Replace('  m_pGUI->DestroyTWAINGUI();', '  PasionLifecycleLog("DS.disableDS.before-destroy-ui");' + $nl + '  m_pGUI->DestroyTWAINGUI();' + $nl + '  PasionLifecycleLog("DS.disableDS.after-destroy-ui");')
$dsSource = $dsSource.Replace('  m_Scanner.Unlock();', '  PasionLifecycleLog("DS.disableDS.before-scanner-unlock");' + $nl + '  m_Scanner.Unlock();' + $nl + '  PasionLifecycleLog("DS.disableDS.after-scanner-unlock");')
$dsSource = $dsSource.Replace('  m_CurrentState = dsState_Open;' + $nl + '  return TWRC_SUCCESS;' + $nl + '}' + $nl + '//////////////////////////////////////////////////////////////////////////////' + $nl + 'TW_INT16 CTWAINDS_FreeImage::getMemoryXfer', '  m_CurrentState = dsState_Open;' + $nl + '  PasionLifecycleLog("DS.disableDS.state-open-return");' + $nl + '  return TWRC_SUCCESS;' + $nl + '}' + $nl + '//////////////////////////////////////////////////////////////////////////////' + $nl + 'TW_INT16 CTWAINDS_FreeImage::getMemoryXfer')

[System.IO.File]::WriteAllText($dsPath, $dsSource, [System.Text.Encoding]::UTF8)
Write-Host "Enabled native file picker for TWAIN ShowUI=TRUE and ShowUI=FALSE."

