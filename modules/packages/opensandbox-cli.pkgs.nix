{ python3Packages, fetchurl }:
let
  py = python3Packages;
  wheel = url: hash: fetchurl { inherit url hash; };
  sdk = py.buildPythonPackage {
    pname = "opensandbox";
    version = "1.2.1";
    format = "wheel";
    src = wheel "https://files.pythonhosted.org/packages/85/a8/f72a8549ff5d076841c9180bfcea251cc8c64adb9ceb3b6d4b919f84f989/opensandbox-1.2.1-py3-none-any.whl" "sha256-Z8khCgbMLBjmIbNLayHOFD4EImtnc+oXkkeDs3mnVYU=";
    dependencies = with py; [ attrs httpcore httpx-sse httpx opentelemetry-api pydantic python-dateutil ];
    pythonImportsCheck = [ "opensandbox" ];
  };
  rich13 = py.buildPythonPackage {
    pname = "rich";
    version = "13.9.4";
    format = "wheel";
    src = wheel "https://files.pythonhosted.org/packages/19/71/39c7c0d87f8d4e6c020a393182060eaefeeae6c01dab6a84ec346f2567df/rich-13.9.4-py3-none-any.whl" "sha256-YEnV5uwFS/J3mrM1gYaWO6wuqJF1kZ1pnjeLmXOMKpA=";
    dependencies = with py; [ markdown-it-py pygments ];
  };
in py.buildPythonApplication {
  pname = "opensandbox-cli";
  version = "1.2.1";
  format = "wheel";
  src = wheel "https://files.pythonhosted.org/packages/93/d8/616ce9777eabc1b0c60c3bd095f5a16809bd046b284c33170118bb404ba1/opensandbox_cli-1.2.1-py3-none-any.whl" "sha256-JWRwDxq5InYuqV9a8Lovou79MsCAtoZoKWy0ApEbV54=";
  dependencies = with py; [ sdk click rich13 pyyaml tomlkit websockets ];
  doInstallCheck = true;
  installCheckPhase = ''$out/bin/osb --version'';
}
