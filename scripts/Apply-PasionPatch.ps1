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

#ifdef TWH_CMP_MSC
static bool PasionSelectFiles(std::vector<std::string>& files)
{
    char buffer[65536] = { 0 };
    OPENFILENAMEA ofn;
    ZeroMemory(&ofn, sizeof(ofn));
    ofn.lStructSize = sizeof(ofn);
    ofn.lpstrFilter = "Image files (*.jpg;*.jpeg;*.png;*.bmp;*.tif;*.tiff)\0*.jpg;*.jpeg;*.png;*.bmp;*.tif;*.tiff\0All files (*.*)\0*.*\0";
    ofn.lpstrFile = buffer;
    ofn.nMaxFile = sizeof(buffer);
    ofn.Flags = OFN_EXPLORER | OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST |
                OFN_ALLOWMULTISELECT | OFN_HIDEREADONLY;
    ofn.lpstrTitle = "Pasion File Scanner - Select documents";
    if (!GetOpenFileNameA(&ofn)) return false;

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
[System.IO.File]::WriteAllText($sourcePath, $source, [System.Text.Encoding]::UTF8)
Write-Host "Patched TWAIN source with multi-file picker."

$projectPath = "upstream/TWAIN-Samples/Twain_DS_sample01/visual_studio/TWAINDS_VS2017.vcxproj"
$project = [System.IO.File]::ReadAllText($projectPath)
$project = $project.Replace("User32.lib;", "User32.lib;comdlg32.lib;")
$project = $project.Replace("user32.lib;", "user32.lib;comdlg32.lib;")
[System.IO.File]::WriteAllText($projectPath, $project, [System.Text.Encoding]::UTF8)
Write-Host "Added common-dialog library dependency."

$identityPath = "upstream/TWAIN-Samples/Twain_DS_sample01/src/CTWAINDS_FreeImage.cpp"
$identity = [System.IO.File]::ReadAllText($identityPath)
$identity = $identity.Replace('"TWAIN Working Group"', '"Pasion Cristiana"')
$identity = $identity.Replace('"Software Scan"', '"Virtual File Scanner"')
$identity = $identity.Replace('"TWAIN2 Software Scanner"', '"Pasion File Scanner"')
[System.IO.File]::WriteAllText($identityPath, $identity, [System.Text.Encoding]::UTF8)
Write-Host "Set TWAIN identity to Pasion File Scanner."
