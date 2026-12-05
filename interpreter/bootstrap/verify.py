#!/usr/bin/env python3
"""Source-only setup artifact assertions; never takes a game input."""
import pathlib,plistlib,sys,zipfile
with zipfile.ZipFile(sys.argv[1]) as archive:
    assert archive.testzip() is None
    root='Payload/TuringComplete.app/'
    info=plistlib.loads(archive.read(root+'Info.plist'))
    assert info['TCBootstrapOnly'] is True and info['CFBundleExecutable']=='TCSetup' and info['CFBundleVersion']==sys.argv[2]
    assert info['UIApplicationSceneManifest']['UISceneConfigurations']['UIWindowSceneSessionRoleApplication'][0]['UISceneDelegateClassName']=='TCSetupSceneDelegate'
    assert archive.read(root+'TCSetup')[:4]==bytes.fromhex('cffaedfe')
    frameworks=set()
    for entry in archive.infolist():
        path=pathlib.PurePosixPath(entry.filename)
        assert not path.is_absolute() and '..' not in path.parts and '\\' not in entry.filename
        assert entry.file_size<=128*1024*1024
        assert path.name not in {'Turing Complete','compile.dylib','game_engine.dylib','libsteam_api.dylib','embedded.mobileprovision'}
        assert not {'asset','TCDownloads','TCConversions','TCCloud'} & set(path.parts)
        if len(path.parts)>3 and path.parts[2]=='Frameworks':frameworks.add(path.parts[3])
    assert frameworks=={name+'.framework' for name in ['AppKitShim','CocoaShim','OpenGLShim','HIToolboxShim','MesaCore','MoltenVK','TCI','TCEvents','TCControls']}
    for framework in frameworks:
        binary=root+'Frameworks/'+framework+'/'+framework.removesuffix('.framework')
        assert archive.read(binary)[:4]==bytes.fromhex('cffaedfe') and archive.getinfo(binary).external_attr>>16 & 0o111
    for required in ['TCControls-source.tgz','UPSTREAM-LICENSE.txt','ThirdParty/PROJECT-LICENSE','ThirdParty/Mesa/SOURCES.md','ThirdParty/Mesa/SHA256SUMS','Frameworks/TCControls.framework/LICENSE','Frameworks/TCControls.framework/THIRD-PARTY-NOTICES.md','Frameworks/TCControls.framework/LICENSES-LIEF.txt']:
        assert len(archive.read(root+required))>0
print('Source-only setup IPA: ordinary UIKit ARM64 entry, nine SDKs and corresponding source/notices; no game or private data PASS')
