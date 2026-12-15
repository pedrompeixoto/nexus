## Install

Nexus needs macOS 27. With the [`gh` CLI](https://cli.github.com), which Nexus also uses to sign in to GitHub:

```sh
gh release download vVERSION --repo pedrompeixoto/nexus --pattern 'Nexus-VERSION.zip*'
shasum -a 256 -c Nexus-VERSION.zip.sha256 && ditto -xk Nexus-VERSION.zip /Applications
open /Applications/Nexus.app
```

If you download the zip with a browser instead, macOS blocks Nexus the first time, because Apple hasn't notarized it. Open it once, then choose **Open Anyway** in System Settings › Privacy & Security.
