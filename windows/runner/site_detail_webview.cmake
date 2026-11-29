set(XIUGOU_WEBVIEW2_SDK_DIR "" CACHE PATH
  "Offline SDK: root of the extracted Microsoft.Web.WebView2 NuGet package")

function(_xiugou_webview2_check root version result)
  set(${result} FALSE PARENT_SCOPE)
  set(manifest "${root}/Microsoft.Web.WebView2.nuspec")
  if(EXISTS "${manifest}" AND EXISTS "${root}/build/native/include/WebView2.h"
     AND EXISTS "${root}/build/native/include/WebView2EnvironmentOptions.h"
     AND EXISTS "${root}/build/native/x64/WebView2LoaderStatic.lib")
    file(READ "${manifest}" metadata)
    string(FIND "${metadata}" "<id>Microsoft.Web.WebView2</id>" id_pos)
    string(FIND "${metadata}" "<version>${version}</version>" version_pos)
    if(NOT id_pos EQUAL -1 AND NOT version_pos EQUAL -1)
      set(${result} TRUE PARENT_SCOPE)
    endif()
  endif()
endfunction()

function(xiugou_add_site_detail_webview target)
  set(version "1.0.2903.40")
  if(NOT CMAKE_SIZEOF_VOID_P EQUAL 8 OR CMAKE_CXX_COMPILER_ARCHITECTURE_ID MATCHES "[Aa][Rr][Mm]")
    message(FATAL_ERROR "The site detail WebView2 loader requires a Windows x64 target")
  endif()

  set(package "microsoft.web.webview2/${version}")
  set(restore_dir "${CMAKE_CURRENT_BINARY_DIR}/webview2-nuget")
  set(restored "${restore_dir}/packages/${package}")
  set(override "${XIUGOU_WEBVIEW2_SDK_DIR}")
  if(NOT override)
    set(override "$ENV{XIUGOU_WEBVIEW2_SDK_DIR}")
  endif()
  if(override)
    set(candidates "${override}")
  else()
    set(candidates)
    if(DEFINED ENV{NUGET_PACKAGES})
      list(APPEND candidates "$ENV{NUGET_PACKAGES}/${package}")
    endif()
    if(DEFINED ENV{USERPROFILE})
      list(APPEND candidates "$ENV{USERPROFILE}/.nuget/packages/${package}")
    endif()
    list(APPEND candidates "${CMAKE_BINARY_DIR}/packages/Microsoft.Web.WebView2.${version}")
    if(EXISTS "${restored}/.nupkg.metadata" AND EXISTS "${restored}/.signature.p7s")
      list(APPEND candidates "${restored}")
    endif()
  endif()

  set(sdk "")
  foreach(candidate IN LISTS candidates)
    file(TO_CMAKE_PATH "${candidate}" candidate)
    _xiugou_webview2_check("${candidate}" "${version}" valid)
    if(valid)
      set(sdk "${candidate}")
      break()
    endif()
  endforeach()

  if(NOT sdk)
    if(override)
      message(FATAL_ERROR "XIUGOU_WEBVIEW2_SDK_DIR must contain the extracted Microsoft.Web.WebView2 ${version} package (nuspec, native headers and x64 static loader)")
    endif()
    if(CMAKE_VS_MSBUILD_COMMAND)
      set(msbuild "${CMAKE_VS_MSBUILD_COMMAND}")
    else()
      find_program(msbuild NAMES MSBuild.exe)
    endif()
    if(NOT msbuild)
      message(FATAL_ERROR "WebView2 SDK not cached: install Visual Studio MSBuild with NuGet restore or set XIUGOU_WEBVIEW2_SDK_DIR")
    endif()

    # Let NuGet verify nuget.org's signed package. Keep its DLL copy targets
    # out of the runner by restoring a separate project in the build tree.
    file(MAKE_DIRECTORY "${restore_dir}")
    file(WRITE "${restore_dir}/NuGet.Config" [=[<configuration>
  <packageSources><clear/><add key="nuget.org" value="https://api.nuget.org/v3/index.json" protocolVersion="3"/></packageSources>
  <fallbackPackageFolders><clear/></fallbackPackageFolders>
</configuration>
]=])
    string(CONFIGURE [=[<Project ToolsVersion="Current" xmlns="http://schemas.microsoft.com/developer/msbuild/2003">
  <PropertyGroup>
    <TargetFrameworkVersion>v4.7.2</TargetFrameworkVersion>
    <RestoreProjectStyle>PackageReference</RestoreProjectStyle>
    <TreatWarningsAsErrors>true</TreatWarningsAsErrors>
    <NuGetAudit>false</NuGetAudit>
  </PropertyGroup>
  <ItemGroup><PackageReference Include="Microsoft.Web.WebView2" Version="[@version@]" ExcludeAssets="all"/></ItemGroup>
  <Import Project="$(MSBuildToolsPath)/Microsoft.CSharp.targets"/>
</Project>
]=] restore_project @ONLY)
    file(WRITE "${restore_dir}/restore.csproj" "${restore_project}")
    message(STATUS "Restoring Microsoft.Web.WebView2 ${version} from nuget.org")
    execute_process(COMMAND "${msbuild}" restore.csproj -nologo -t:Restore
      "-p:RestoreConfigFile=${restore_dir}/NuGet.Config" "-p:RestorePackagesPath=${restore_dir}/packages"
      WORKING_DIRECTORY "${restore_dir}" RESULT_VARIABLE rc)
    _xiugou_webview2_check("${restored}" "${version}" valid)
    if(NOT rc STREQUAL "0" OR NOT valid OR NOT EXISTS "${restored}/.signature.p7s")
      message(FATAL_ERROR "Could not restore signed Microsoft.Web.WebView2 ${version}; for offline builds set XIUGOU_WEBVIEW2_SDK_DIR")
    endif()
    set(sdk "${restored}")
  endif()

  message(STATUS "Using Microsoft.Web.WebView2 ${version} SDK: ${sdk}")
  target_include_directories(${target} SYSTEM PRIVATE "${sdk}/build/native/include")
  target_link_libraries(${target} PRIVATE "${sdk}/build/native/x64/WebView2LoaderStatic.lib" version shlwapi)
endfunction()
