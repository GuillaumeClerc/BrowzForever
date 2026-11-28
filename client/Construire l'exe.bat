@echo off
chcp 65001 >nul
rem Browz Forever : fabrique BrowzClient.exe (un seul fichier, sans fenetre, sans Python chez les officiers).
rem A lancer une fois par Bellock apres chaque mise a jour du client. Il faut Python (py) sur ce PC.
cd /d "%~dp0"
echo Installation de PyInstaller...
py -m pip install --user --upgrade pyinstaller
if errorlevel 1 goto err
echo Fabrication de BrowzClient.exe...
py -m PyInstaller --onefile --noconsole --clean --name BrowzClient browz_client.py
if errorlevel 1 goto err
rem le client qui tourne bloque le remplacement de l exe : on le ferme (il est relance a la fin)
taskkill /im BrowzClient.exe /f >nul 2>&1
timeout /t 2 /nobreak >nul
copy /y "dist\BrowzClient.exe" "BrowzClient.exe" >nul
if errorlevel 1 (
  echo.
  echo ERREUR : impossible de remplacer BrowzClient.exe dans ce dossier. Il est sans doute ouvert :
  echo ferme BrowzClient dans le Gestionnaire des taches, puis relance ce fichier.
  pause
  exit /b 1
)
fc /b "dist\BrowzClient.exe" "BrowzClient.exe" >nul
if errorlevel 1 (
  echo.
  echo ERREUR : BrowzClient.exe n a pas ete remplace par la nouvelle version. Relance ce fichier.
  pause
  exit /b 1
)
rmdir /s /q build 2>nul
del /q BrowzClient.spec 2>nul
if exist "signature_privee.json" (
  py signer.py BrowzClient.exe
  if errorlevel 1 goto err
) else (
  echo ATTENTION : signature_privee.json absent, BrowzClient.exe n est pas signe : les clients refuseront la mise a jour.
)
rem relance le client installe (celui du demarrage du PC) : il se mettra a jour tout seul apres la release
if exist "%LOCALAPPDATA%\BrowzForever\Client\BrowzClient.exe" start "" "%LOCALAPPDATA%\BrowzForever\Client\BrowzClient.exe"
echo.
echo OK : BrowzClient.exe et BrowzClient.exe.sig sont prets dans ce dossier.
echo Release GitHub : etiquette client-vNN, joindre LES DEUX fichiers (BrowzClient.exe et BrowzClient.exe.sig).
pause
exit /b 0
:err
echo.
echo ERREUR pendant la fabrication. Envoie une capture de cette fenetre a Claude.
pause
exit /b 1
