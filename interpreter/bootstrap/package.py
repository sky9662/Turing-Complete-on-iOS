#!/usr/bin/env python3
"""Package only the pinned open-source SDK and our UIKit entry; no game input."""
import json,pathlib,plistlib,shutil,sys
out=pathlib.Path(sys.argv[1]);kit=pathlib.Path(sys.argv[2]);mesa=pathlib.Path(sys.argv[3]);version=sys.argv[4]
app=out/'Payload/TuringComplete.app';frameworks=app/'Frameworks';frameworks.mkdir(parents=True,exist_ok=True)
names={'AppKitShim','CocoaShim','OpenGLShim','HIToolboxShim','MesaCore','MoltenVK','TCI','TCEvents','TCControls'}
for name in sorted(names):
    candidates=list(kit.glob(f'**/{name}.framework'))
    if not candidates:candidates=list(mesa.glob(f'**/{name}.framework'))
    assert len(candidates)==1 and candidates[0].is_dir()
    shutil.copytree(candidates[0],frameworks/(name+'.framework'))
    (frameworks/(name+'.framework')/name).chmod(0o755)
assert len(list(frameworks.iterdir()))==9
icons=frameworks/'TCControls.framework/AppIcons'
info={
 'CFBundleIdentifier':'com.sky9662.tcphonesetup','CFBundleName':'Turing Complete Setup','CFBundleDisplayName':'Turing Complete Setup',
 'CFBundleExecutable':'TCSetup','CFBundlePackageType':'APPL','CFBundleVersion':version,'CFBundleShortVersionString':'0.1',
 'CFBundleDevelopmentRegion':'en','MinimumOSVersion':'17.0','UIDeviceFamily':[1,2],'LSRequiresIPhoneOS':True,
 'UIRequiresFullScreen':True,'UILaunchScreen':{},'UIFileSharingEnabled':True,'LSSupportsOpeningDocumentsInPlace':True,
 'TCBootstrapOnly':True,
 'UISupportedInterfaceOrientations':['UIInterfaceOrientationPortrait','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight'],
 'UISupportedInterfaceOrientations~ipad':['UIInterfaceOrientationPortrait','UIInterfaceOrientationPortraitUpsideDown','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight'],
 'UIApplicationSceneManifest':{'UIApplicationSupportsMultipleScenes':False,'UISceneConfigurations':{'UIWindowSceneSessionRoleApplication':[{'UISceneConfigurationName':'Default','UISceneDelegateClassName':'TCSetupSceneDelegate'}]}}
}
icon_manifest=plistlib.loads((icons/'TCAppIcons.plist').read_bytes());assert icon_manifest['schema']==1
icon_info=icon_manifest['info']
for key in ['CFBundleIcons','CFBundleIcons~ipad']:info[key]=icon_info[key]
for icon in icons.glob('*.png'):shutil.copy2(icon,app/icon.name)
(app/'Info.plist').write_bytes(plistlib.dumps(info))
shutil.copy2(kit/'TCControls-source.tgz',app/'TCControls-source.tgz')
notices=app/'ThirdParty';notices.mkdir()
for path in mesa.rglob('ThirdParty'):
    if path.is_dir():shutil.copytree(path,notices/'Mesa',dirs_exist_ok=True)
licenses=list(mesa.rglob('UPSTREAM-LICENSE.txt'));assert len(licenses)==1
shutil.copy2(licenses[0],notices/'UPSTREAM-LICENSE.txt')
shutil.copy2(licenses[0],app/'UPSTREAM-LICENSE.txt')
shutil.copy2(pathlib.Path(__file__).resolve().parents[1]/'controls/LICENSE',notices/'PROJECT-LICENSE')
# Commercial Mac executable/library/resources have no input path in this recipe.
assert not any((app/p).exists() for p in ['Turing Complete','asset','Frameworks/compile.dylib','Frameworks/game_engine.dylib','Frameworks/libsteam_api.dylib'])
print(json.dumps({'setup_only':True,'sdk_frameworks':len(names),'version':version,'game_content':False}))
