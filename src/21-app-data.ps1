# Catálogo de apps. Base: catálogo do WinUtil (Chris Titus Tech, licença MIT) + extras do Frias.dev.
# Colunas: winget | nome | categoria | foss | choco | ícone | descrição pt-BR | descrição en
function Get-FriasAppTable {
@'
Brave.Brave | Brave | browsers | 1 | brave | brave.com | Navegador focado em privacidade, com bloqueio de anúncios embutido. | Privacy-focused browser with a built-in ad blocker.
Hibbiki.Chromium | Chromium | browsers | 1 | chromium | chromium.org | Base open source do Chrome, sem os serviços do Google. | The open-source base of Chrome, without Google services.
Mozilla.Firefox | Firefox | browsers | 1 | Firefox | firefox.com | Navegador livre da Mozilla, com foco em privacidade e extensões. | Mozilla's free browser, focused on privacy and extensions.
Mozilla.Firefox.ESR | Firefox ESR | browsers | 1 | FirefoxESR | firefox.com | Versão de suporte estendido do Firefox, com menos mudanças. Boa para empresas. | Extended Support Release of Firefox, with fewer changes. Good for businesses.
Ablaze.Floorp | Floorp | browsers | 1 | floorp | floorp.app | Navegador baseado no Firefox, cheio de opções de personalização. | Firefox-based browser packed with customization options.
Google.Chrome | Google Chrome | browsers | 0 | GoogleChrome | google.com/chrome | Navegador do Google, rápido e com sincronização da conta. | Google's browser, fast and synced with your account.
ImputNet.Helium | Helium | browsers | 1 | helium | helium.computer | Navegador leve baseado no Chromium, sem rastreamento e com bloqueador de anúncios. | Lightweight Chromium-based browser with no tracking and a built-in ad blocker.
LibreWolf.LibreWolf | LibreWolf | browsers | 1 | librewolf | librewolf.net | Firefox ajustado para privacidade, sem telemetria e com bloqueador de anúncios. | Privacy-tuned Firefox with no telemetry and an ad blocker included.
Microsoft.Edge | Microsoft Edge | browsers | 0 | microsoft-edge | microsoft.com/edge | Navegador da Microsoft que já vem no Windows, baseado no Chromium. | Microsoft's Chromium-based browser that ships with Windows.
MullvadVPN.MullvadBrowser | Mullvad Browser | browsers | 1 |  | mullvad.net | Navegador anti-rastreamento feito pela Mullvad com o Tor Project, sem a rede Tor. | Anti-tracking browser by Mullvad and the Tor Project, without the Tor network.
Opera.Opera | Opera | browsers | 0 | Opera | opera.com | Navegador com VPN gratuita, bloqueador de anúncios e mensageiros na barra lateral. | Browser with a free VPN, ad blocker and messengers in the sidebar.
Opera.OperaGX | Opera GX | browsers | 0 | opera-gx | operagx.gg | Versão gamer do Opera, com limite de RAM e CPU e integração com Twitch e Discord. | Gaming version of Opera with RAM/CPU limiters and Twitch and Discord integration.
TorProject.TorBrowser | Tor Browser | browsers | 1 | tor-browser | torproject.org | Navega pela rede Tor para esconder sua localização e evitar rastreamento. | Browses through the Tor network to hide your location and avoid tracking.
eloston.ungoogled-chromium | Ungoogled Chromium | browsers | 1 | ungoogled-chromium |  | Chromium sem nenhuma dependência dos serviços do Google. | Chromium with all dependencies on Google services removed.
Vivaldi.Vivaldi | Vivaldi | browsers | 0 | Vivaldi | vivaldi.com | Navegador muito personalizável, com abas empilhadas, e-mail e agenda embutidos. | Highly customizable browser with tab stacks and built-in mail and calendar.
Waterfox.Waterfox | Waterfox | browsers | 1 | waterfox | waterfox.net | Navegador baseado no Firefox, focado em privacidade e desempenho. | Firefox-based browser focused on privacy and performance.
Zen-Team.Zen-Browser | Zen Browser | browsers | 1 |  | zen-browser.app | Navegador baseado no Firefox com abas verticais e visual moderno. | Firefox-based browser with vertical tabs and a modern look.
Betterbird.Betterbird | Betterbird | communication | 1 | betterbird | betterbird.eu | Versão melhorada do Thunderbird, com correções e recursos extras. | An improved Thunderbird build with extra fixes and features.
ChatterinoTeam.Chatterino | Chatterino | communication | 1 | chatterino | chatterino.com | Cliente de chat da Twitch leve e cheio de recursos. | Lightweight, feature-rich Twitch chat client.
Discord.Discord | Discord | communication | 0 | discord | discord.com | Chat de voz, vídeo e texto para comunidades e amigos. | Voice, video and text chat for communities and friends.
SpikeHD.Dorion | Dorion | communication | 1 | dorion |  | Cliente alternativo e leve do Discord, com suporte a temas e plugins. | Lightweight alternative Discord client with themes and plugins.
Element.Element | Element | communication | 1 | element-desktop | element.io | Mensageiro seguro e descentralizado baseado no protocolo Matrix. | Secure, decentralized messenger built on the Matrix protocol.
Microsoft.Teams | Microsoft Teams | communication | 0 | microsoft-teams-new-bootstrapper | teams.microsoft.com | Chat, reuniões e colaboração da Microsoft para trabalho e escola. | Microsoft's chat, meetings and collaboration for work and school.
Proton.ProtonMail | Proton Mail | communication | 1 | protonmail | proton.me | App de e-mail criptografado da Proton para o desktop. | Proton's encrypted email app for the desktop.
Tox.qTox | qTox | communication | 1 | qtox |  | Mensageiro P2P criptografado, sem servidores centrais. | Encrypted peer-to-peer messenger with no central servers.
OpenWhisperSystems.Signal | Signal | communication | 1 | signal | signal.org/download | Mensageiro com criptografia de ponta a ponta. Precisa do app no celular. | End-to-end encrypted messenger. Requires the phone app.
SlackTechnologies.Slack | Slack | communication | 0 | slack | slack.com | Chat em canais para equipes e empresas. | Channel-based chat for teams and companies.
TeamSpeakSystems.TeamSpeakClient | TeamSpeak 3 | communication | 0 | teamspeak | teamspeak.com | Chat de voz com baixa latência, muito usado em jogos. | Low-latency voice chat, popular for gaming.
TeamSpeakSystems.TeamSpeakClient.Beta.6 | TeamSpeak 6 | communication | 0 |  | teamspeak.com | Nova geração do TeamSpeak, com visual novo, vídeo e compartilhamento de tela. | Next-gen TeamSpeak with a new look, video and screen sharing.
Telegram.TelegramDesktop | Telegram | communication | 1 | telegram | telegram.org | Mensageiro rápido na nuvem, com grupos e canais grandes. | Fast cloud messenger with large groups and channels.
Mozilla.Thunderbird | Thunderbird | communication | 1 | thunderbird | thunderbird.net | Cliente de e-mail, agenda e contatos da Mozilla. | Mozilla's email, calendar and contacts client.
Vencord.Vesktop | Vesktop | communication | 1 |  | vesktop.dev | Cliente do Discord com Vencord embutido, mais leve e com compartilhamento de tela melhor. | Discord client with Vencord built in, lighter and with better screen sharing.
Rakuten.Viber | Viber | communication | 0 | viber | viber.com | Mensagens e chamadas gratuitas com criptografia. | Free encrypted messages and calls.
9NKSQGP7F2NH | WhatsApp | communication | 0 |  | whatsapp.com | WhatsApp no PC, com conversas, chamadas de voz e vídeo. | WhatsApp on your PC, with chats and voice and video calls.
Zoom.Zoom | Zoom | communication | 0 | zoom | zoom.us | Videochamadas e reuniões online. | Video calls and online meetings.
Microsoft.DotNet.SDK.10 | .NET SDK 10 | development | 1 | dotnet-sdk | dotnet.microsoft.com | Kit para criar e compilar apps .NET 10 (C#, F#), a versão LTS atual. | Kit to build and compile .NET 10 apps (C#, F#), the current LTS.
EclipseAdoptium.Temurin.21.JDK | Eclipse Temurin 21 | development | 1 | temurin21 | adoptium.net | JDK 21 gratuito e open source da Eclipse, para Java e Kotlin. | Free, open-source JDK 21 from Eclipse, for Java and Kotlin.
DenoLand.Deno | Deno | development | 1 | deno | deno.com | Runtime de JavaScript e TypeScript com segurança e ferramentas embutidas. | JavaScript and TypeScript runtime with built-in security and tooling.
PHP.PHP.8.4 | PHP 8.4 | development | 1 | php | php.net | Linguagem PHP para rodar e testar projetos web localmente. | The PHP language to run and test web projects locally.
LLVM.LLVM | LLVM (Clang) | development | 1 | llvm | llvm.org | Compilador Clang e ferramentas para C e C++. | Clang compiler and tools for C and C++.
MSYS2.MSYS2 | MSYS2 | development | 1 | msys2 | msys2.org | Ambiente com GCC, make e pacotes Unix para compilar C e C++ no Windows. | Environment with GCC, make and Unix packages to build C and C++ on Windows.
Microsoft.DotNet.SDK.9 | .NET SDK 9 | development | 1 | dotnet-9.0-sdk | dotnet.microsoft.com | Kit para criar e compilar apps .NET 9 (C#, F#). | Kit to build and compile .NET 9 apps (C#, F#).
Amazon.Corretto.21.JDK | Amazon Corretto 21 | development | 1 | corretto21jdk | aws.amazon.com | JDK gratuito da Amazon para Java 21 (LTS). | Amazon's free JDK for Java 21 (LTS).
Amazon.Corretto.25.JDK | Amazon Corretto 25 | development | 1 | corretto25jdk | aws.amazon.com | JDK gratuito da Amazon para Java 25 (LTS). | Amazon's free JDK for Java 25 (LTS).
Amazon.Corretto.8.JDK | Amazon Corretto 8 | development | 1 | corretto8jdk | aws.amazon.com | JDK gratuito da Amazon para Java 8 (LTS), para sistemas legados. | Amazon's free JDK for Java 8 (LTS), for legacy systems.
Google.AndroidStudio | Android Studio | development | 0 | AndroidStudio | developer.android.com | IDE oficial para criar apps Android, com emulador. | Official IDE for building Android apps, with an emulator.
ArduinoSA.IDE.stable | Arduino IDE | development | 1 | arduino | arduino.cc | Programe e grave código em placas Arduino e compatíveis. | Write and upload code to Arduino and compatible boards.
Bruno.Bruno | Bruno | development | 1 | bruno | usebruno.com | Cliente de APIs open source que salva as coleções em arquivos locais. | Open-source API client that stores collections as local files.
Oven-sh.Bun | Bun | development | 1 | bun | bun.sh | Runtime JavaScript rápido com gerenciador de pacotes e bundler. | Fast JavaScript runtime with a package manager and bundler.
OpenAI.ChatGPT | ChatGPT | development | 0 |  | chatgpt.com | App oficial do ChatGPT para Windows. | Official ChatGPT app for Windows.
Anthropic.Claude | Claude | development | 0 | claude | claude.ai | App do Claude, o assistente de IA da Anthropic. | App for Claude, Anthropic's AI assistant.
Anthropic.ClaudeCode | Claude Code | development | 0 | claude-code | code.claude.com | Agente de programação da Anthropic que roda no terminal. | Anthropic's coding agent that runs in your terminal.
Kitware.CMake | CMake | development | 1 | cmake | cmake.org | Gera builds multiplataforma para projetos C e C++. | Cross-platform build generator for C and C++ projects.
OpenAI.Codex | Codex CLI | development | 1 | codex | developers.openai.com | Agente de programação da OpenAI que roda no terminal. | OpenAI's coding agent that runs in your terminal.
Anysphere.Cursor | Cursor | development | 0 | cursoride | cursor.com | Editor de código baseado no VS Code com IA integrada. | VS Code-based code editor with built-in AI.
DBeaver.DBeaver.Community | DBeaver | development | 1 | dbeaver | dbeaver.io | Cliente de banco de dados universal (MySQL, PostgreSQL, SQL Server e mais). | Universal database client (MySQL, PostgreSQL, SQL Server and more).
Docker.DockerDesktop | Docker Desktop | development | 0 | docker-desktop | docker.com | Rode containers no Windows com interface gráfica. | Run containers on Windows with a graphical interface.
Schniz.fnm | Fast Node Manager | development | 1 | fnm |  | Instala e alterna versões do Node.js rapidinho. | Installs and switches Node.js versions quickly.
junegunn.fzf | fzf | development | 1 | fzf |  | Busca difusa no terminal para arquivos, histórico e mais. | Fuzzy finder for the terminal: files, history and more.
Git.Git | Git | development | 1 | git | git-scm.com | Controle de versão para código, com Git Bash. | Version control for code, with Git Bash.
GitExtensionsTeam.GitExtensions | Git Extensions | development | 1 | gitextensions | gitextensions.github.io | Interface gráfica completa para usar o Git. | Full-featured graphical interface for Git.
GitHub.cli | GitHub CLI | development | 1 | gh | url:https://github.githubassets.com/favicons/favicon-dark.png | Use o GitHub pelo terminal: PRs, issues e repositórios. | Use GitHub from the terminal: PRs, issues and repos.
GitHub.GitHubDesktop | GitHub Desktop | development | 1 | github-desktop | desktop.github.com | App simples para usar Git e GitHub sem linha de comando. | Simple app to use Git and GitHub without the command line.
GoLang.Go | Go | development | 1 | golang | go.dev | Linguagem do Google, simples e rápida, ótima para back-end. | Google's simple, fast language, great for back ends.
GodotEngine.GodotEngine | Godot Engine | development | 1 | godot | godotengine.org | Motor de jogos 2D e 3D livre e leve. | Free, lightweight 2D and 3D game engine.
HeidiSQL.HeidiSQL | HeidiSQL | development | 1 | HeidiSQL | heidisql.com | Cliente leve para MySQL, MariaDB, PostgreSQL e SQL Server. | Lightweight client for MySQL, MariaDB, PostgreSQL and SQL Server.
Hugo.Hugo.Extended | Hugo | development | 1 | hugo-extended | gohugo.io | Gerador de sites estáticos muito rápido. | Very fast static site generator.
Insomnia.Insomnia | Insomnia | development | 1 | insomnia-rest-api-client | insomnia.rest | Cliente para testar APIs REST, GraphQL e gRPC. | Client for testing REST, GraphQL and gRPC APIs.
JetBrains.Toolbox | JetBrains Toolbox | development | 0 | jetbrainstoolbox | jetbrains.com | Instala e atualiza as IDEs da JetBrains (IntelliJ, PyCharm, etc.). | Installs and updates JetBrains IDEs (IntelliJ, PyCharm, etc.).
JesseDuffield.lazygit | lazygit | development | 1 | lazygit |  | Interface de terminal simples para comandos Git. | Simple terminal UI for Git commands.
ElementLabs.LMStudio | LM Studio | development | 0 | lmstudio | lmstudio.ai | Baixe e rode modelos de IA localmente, com interface amigável. | Download and run AI models locally with a friendly interface.
rjpcomputing.luaforwindows | Lua for Windows | development | 1 | Lua |  | Ambiente Lua para Windows com bibliotecas e exemplos. | Lua environment for Windows with libraries and examples.
MongoDB.Compass.Full | MongoDB Compass | development | 0 | mongodb-compass | mongodb.com | Interface gráfica oficial para explorar e consultar bancos MongoDB. | Official GUI to explore and query MongoDB databases.
Oracle.MySQLWorkbench | MySQL Workbench | development | 1 | mysql.workbench | mysql.com | Ferramenta oficial para modelar e administrar bancos MySQL. | Official tool to design and manage MySQL databases.
Neovim.Neovim | Neovim | development | 1 | neovim | neovim.io | Editor de texto modal no terminal, evolução do Vim. | Modal terminal text editor, the evolution of Vim.
OpenJS.NodeJS | Node.js (Current) | development | 1 | nodejs | nodejs.org | Versão mais recente do Node.js, com os recursos novos. | Latest Node.js release with the newest features.
OpenJS.NodeJS.LTS | Node.js LTS | development | 1 | nodejs-lts | nodejs.org | JavaScript fora do navegador, versão de suporte longo (recomendada). | JavaScript outside the browser, long-term support version (recommended).
Notepad++.Notepad++ | Notepad++ | development | 1 | notepadplusplus | notepad-plus-plus.org | Editor de texto e código leve, com abas e realce de sintaxe. | Lightweight text and code editor with tabs and syntax highlighting.
JanDeDobbeleer.OhMyPosh | Oh My Posh | development | 1 | oh-my-posh | ohmyposh.dev | Deixa o prompt do terminal bonito e informativo. | Makes your terminal prompt pretty and informative.
Ollama.Ollama | Ollama | development | 1 | Ollama | ollama.com | Rode modelos de IA como Llama e Gemma no seu PC. | Run AI models like Llama and Gemma on your PC.
Anomaly.OpenCode | OpenCode | development | 1 | opencode |  | Agente de programação com IA open source para o terminal. | Open-source AI coding agent for the terminal.
PostgreSQL.pgAdmin | pgAdmin 4 | development | 1 | pgadmin4 | pgadmin.org | Ferramenta oficial para administrar bancos PostgreSQL. | Official tool to manage PostgreSQL databases.
pnpm.pnpm | pnpm | development | 1 | pnpm | pnpm.io | Gerenciador de pacotes Node.js rápido e econômico em disco. | Fast, disk-efficient Node.js package manager.
Postman.Postman | Postman | development | 0 | postman | postman.com | Plataforma para testar e documentar APIs. | Platform for testing and documenting APIs.
Python.Python.3.14 | Python 3 | development | 1 | python | python.org | Linguagem versátil para automação, dados, IA e web. | Versatile language for automation, data, AI and web.
BurntSushi.ripgrep.MSVC | ripgrep | development | 1 | ripgrep |  | Busca texto em arquivos de forma muito rápida no terminal. | Searches text in files very quickly from the terminal.
RubyInstallerTeam.Ruby.4.0 | Ruby | development | 1 | ruby | rubyinstaller.org | Linguagem Ruby para Windows, com o RubyInstaller. | The Ruby language for Windows, via RubyInstaller.
Rustlang.Rustup | Rust (rustup) | development | 1 | rustup.install | rust-lang.org | Instalador oficial do Rust, gerencia versões e ferramentas. | Official Rust installer; manages toolchains and tools.
Starship.Starship | Starship | development | 1 | starship | starship.rs | Prompt de terminal rápido e personalizável para qualquer shell. | Fast, customizable terminal prompt for any shell.
SublimeHQ.SublimeText.4 | Sublime Text | development | 0 | sublimetext4 | sublimetext.com | Editor de código rápido e elegante. | Fast, elegant code editor.
Unity.UnityHub | Unity Hub | development | 0 | unity-hub | unity.com | Instala o motor Unity e gerencia seus projetos de jogos. | Installs the Unity engine and manages your game projects.
astral-sh.uv | uv | development | 1 | uv | astral.sh | Gerenciador de pacotes e projetos Python extremamente rápido. | Extremely fast Python package and project manager.
Hashicorp.Vagrant | Vagrant | development | 0 | vagrant | developer.hashicorp.com | Cria e gerencia ambientes de máquinas virtuais por código. | Builds and manages virtual machine environments from code.
Microsoft.VisualStudio.2022.Community | Visual Studio 2022 | development | 0 | visualstudio2022community |  | IDE completa da Microsoft para C#, C++ e .NET (Community). | Microsoft's full IDE for C#, C++ and .NET (Community).
Microsoft.VisualStudio.Community | Visual Studio 2026 | development | 0 | visualstudio2026community |  | Nova versão da IDE da Microsoft para C#, C++ e .NET (Community). | New version of Microsoft's IDE for C#, C++ and .NET (Community).
Microsoft.VisualStudioCode | VS Code | development | 1 | vscode | code.visualstudio.com | Editor de código da Microsoft, leve e com milhares de extensões. | Microsoft's lightweight code editor with thousands of extensions.
VSCodium.VSCodium | VSCodium | development | 1 | vscodium | vscodium.com | VS Code sem telemetria e sem a marca da Microsoft. | VS Code without telemetry or Microsoft branding.
Yarn.Yarn | Yarn | development | 1 | yarn | yarnpkg.com | Gerenciador de pacotes para projetos JavaScript. | Package manager for JavaScript projects.
ZedIndustries.Zed | Zed | development | 1 | zed | zed.dev | Editor de código muito rápido, com colaboração e IA. | Very fast code editor with collaboration and AI.
Adobe.Acrobat.Reader.64-bit | Adobe Acrobat Reader | documents | 0 | adobereader | adobe.com | Leitor de PDF da Adobe, com assinatura e comentários. | Adobe's PDF reader, with signing and comments.
Anki.Anki | Anki | documents | 1 | anki | apps.ankiweb.net | Flashcards com repetição espaçada para estudar e memorizar. | Spaced-repetition flashcards for studying and memorizing.
Foxit.FoxitReader | Foxit PDF Reader | documents | 0 | FoxitReader | foxit.com | Leitor de PDF leve e rápido. | Lightweight, fast PDF reader.
Joplin.Joplin | Joplin | documents | 1 | joplin | joplinapp.org | Anotações e listas em Markdown com sincronização e criptografia. | Markdown notes and to-dos with sync and encryption.
TheDocumentFoundation.LibreOffice | LibreOffice | documents | 1 | libreoffice-fresh | libreoffice.org | Pacote de escritório livre: textos, planilhas e apresentações. | Free office suite: documents, spreadsheets and presentations.
Microsoft.Office | Microsoft 365 (Office) | documents | 0 | Office365Business | microsoft365.com | Word, Excel, PowerPoint e Outlook. Precisa de assinatura ou licença. | Word, Excel, PowerPoint and Outlook. Requires a subscription or license.
Cyanfish.NAPS2 | NAPS2 | documents | 1 | naps2 | naps2.com | Digitaliza documentos do scanner direto para PDF. | Scans documents straight to PDF.
Notion.Notion | Notion | documents | 0 | notion | notion.so | Notas, documentos, tarefas e wikis num lugar só. | Notes, docs, tasks and wikis in one place.
Obsidian.Obsidian | Obsidian | documents | 0 | obsidian | obsidian.md | Notas em Markdown conectadas, guardadas no seu PC. | Linked Markdown notes stored on your PC.
KDE.Okular | Okular | documents | 1 | okular | okular.kde.org | Visualizador de documentos (PDF, ePub e mais) do KDE. | KDE's document viewer (PDF, ePub and more).
ONLYOFFICE.DesktopEditors | ONLYOFFICE | documents | 1 | onlyoffice | onlyoffice.com | Pacote de escritório com ótima compatibilidade com arquivos do Office. | Office suite with great Microsoft Office file compatibility.
geeksoftwareGmbH.PDF24Creator | PDF24 Creator | documents | 0 | pdf24 | tools.pdf24.org | Cria, junta, comprime e converte PDFs de graça. | Create, merge, compress and convert PDFs for free.
PDFgear.PDFgear | PDFgear | documents | 0 | pdfgear | pdfgear.com | Editor de PDF gratuito com assistente de IA. | Free PDF editor with an AI assistant.
PDFsam.PDFsam | PDFsam Basic | documents | 1 | pdfsam | pdfsam.org | Divide, junta e reorganiza páginas de PDFs. | Split, merge and rearrange PDF pages.
TrackerSoftware.PDF-XChangeEditor | PDF-XChange Editor | documents | 0 | PDFXchangeEditor | pdf-xchange.com | Visualizador e editor de PDF com anotações e OCR. | PDF viewer and editor with annotations and OCR.
pbek.QOwnNotes | QOwnNotes | documents | 1 | qownnotes | qownnotes.org | Notas em Markdown em arquivos locais, com integração ao Nextcloud. | Markdown notes in local files with Nextcloud integration.
Automattic.Simplenote | Simplenote | documents | 1 | simplenote | simplenote.com | Notas simples sincronizadas entre dispositivos. | Simple notes synced across devices.
SumatraPDF.SumatraPDF | SumatraPDF | documents | 1 | sumatrapdf | sumatrapdfreader.org | Leitor de PDF, ePub e quadrinhos minimalista e muito leve. | Minimal, very light reader for PDF, ePub and comics.
Kingsoft.WPSOffice | WPS Office | documents | 0 | wps-office-free | wps.com | Pacote de escritório gratuito compatível com arquivos do Office. | Free office suite compatible with Microsoft Office files.
Xournal++.Xournal++ | Xournal++ | documents | 1 | xournalplusplus | xournalpp.github.io | Anotações à mão e em PDFs, ótimo com caneta. | Handwritten notes and PDF annotation, great with a pen.
DigitalScholar.Zotero | Zotero | documents | 1 | zotero | zotero.org | Organiza referências e gera citações para trabalhos acadêmicos. | Organizes references and generates citations for academic work.
Amazon.Games | Amazon Games | games | 0 | amazongames | amazongames.com | Launcher para jogar os jogos do Prime Gaming e da Amazon. | Launcher for Prime Gaming and Amazon games.
Blizzard.BattleNet | Battle.net | games | 0 |  | battle.net | Launcher da Blizzard para Diablo, Overwatch, WoW e Call of Duty. | Blizzard's launcher for Diablo, Overwatch, WoW and Call of Duty.
Cemu.Cemu | Cemu | games | 1 | cemu | cemu.info | Emulador de Wii U. | Wii U emulator.
Overwolf.CurseForge | CurseForge | games | 0 |  | overwolf.com | Instala e gerencia mods de Minecraft, WoW e outros jogos. | Installs and manages mods for Minecraft, WoW and other games.
ElectronicArts.EADesktop | EA app | games | 0 | ea-app | ea.com | Launcher da Electronic Arts para FC, Battlefield, The Sims e outros. | Electronic Arts' launcher for FC, Battlefield, The Sims and more.
ES-DE.EmulationStation-DE | EmulationStation DE | games | 1 |  | es-de.org | Interface para organizar e abrir jogos de vários emuladores. | Front end to organize and launch games across emulators.
EpicGames.EpicGamesLauncher | Epic Games Launcher | games | 0 | epicgameslauncher | epicgames.com | Loja da Epic com Fortnite e jogos grátis toda semana. | Epic's store with Fortnite and free games every week.
Nvidia.GeForceNow | GeForce NOW | games | 0 | nvidia-geforce-now | nvidia.com | Jogue na nuvem da NVIDIA os jogos que você já tem. | Play the games you own on NVIDIA's cloud.
GOG.Galaxy | GOG Galaxy | games | 0 | goggalaxy | gog.com | Launcher da GOG que junta jogos de várias lojas. | GOG's launcher that brings games from many stores together.
HeroicGamesLauncher.HeroicGamesLauncher | Heroic Games Launcher | games | 1 | heroic-games-launcher | heroicgameslauncher.com | Launcher alternativo e livre para Epic, GOG e Amazon. | Free alternative launcher for Epic, GOG and Amazon.
ItchIo.Itch | itch.io | games | 1 | itch | itch.io | App da itch.io para baixar e jogar jogos indie. | itch.io app to download and play indie games.
RiotGames.LeagueOfLegends.BR | League of Legends (BR) | games | 0 |  | leagueoflegends.com | MOBA da Riot Games, instalado para o servidor do Brasil. | Riot Games' MOBA, installed for the Brazil server.
Mojang.MinecraftLauncher | Minecraft Launcher | games | 0 | minecraft-launcher | minecraft.net | Launcher oficial do Minecraft Java e Bedrock. | Official launcher for Minecraft Java and Bedrock.
Modrinth.ModrinthApp | Modrinth App | games | 1 | modrinth-app | modrinth.com | Launcher de Minecraft com instalação fácil de mods e modpacks. | Minecraft launcher with easy mod and modpack installs.
Playnite.Playnite | Playnite | games | 1 | playnite | playnite.link | Biblioteca única para jogos de todas as lojas e emuladores. | One library for games from every store and emulator.
PrismLauncher.PrismLauncher | Prism Launcher | games | 1 | prismlauncher | prismlauncher.org | Launcher de Minecraft para gerenciar várias instâncias e mods. | Minecraft launcher to manage multiple instances and mods.
Roblox.Roblox | Roblox | games | 0 |  | roblox.com | Plataforma para jogar e criar jogos com a comunidade. | Platform to play and create games with the community.
RockstarGames.Launcher | Rockstar Games Launcher | games | 0 | rockstar-launcher | rockstargames.com | Launcher da Rockstar para GTA V, Red Dead Redemption 2 e outros. | Rockstar's launcher for GTA V, Red Dead Redemption 2 and more.
Valve.Steam | Steam | games | 0 | steam-client | store.steampowered.com | A maior loja de jogos para PC. | The largest PC game store.
Ubisoft.Connect | Ubisoft Connect | games | 0 | ubisoft-connect | ubisoftconnect.com | Launcher da Ubisoft para Assassin's Creed, Rainbow Six e outros. | Ubisoft's launcher for Assassin's Creed, Rainbow Six and more.
RiotGames.Valorant.BR | VALORANT (BR) | games | 0 |  | playvalorant.com | FPS tático da Riot Games, instalado para o servidor do Brasil. | Riot Games' tactical FPS, installed for the Brazil server.
VirtualDesktop.Streamer | Virtual Desktop Streamer | games | 0 |  | vrdesktop.net | Transmite o PC para óculos VR como o Meta Quest pelo Wi-Fi. | Streams your PC to VR headsets like Meta Quest over Wi-Fi.
Microsoft.DotNet.DesktopRuntime.10 | .NET Desktop Runtime 10 | microsoft | 1 | dotnet-10.0-runtime | dotnet.microsoft.com | Necessário para rodar apps de desktop feitos em .NET 10. | Required to run desktop apps built on .NET 10.
Microsoft.DotNet.DesktopRuntime.6 | .NET Desktop Runtime 6 | microsoft | 1 | dotnet-6.0-runtime | dotnet.microsoft.com | Necessário para rodar apps de desktop feitos em .NET 6. | Required to run desktop apps built on .NET 6.
Microsoft.DotNet.DesktopRuntime.8 | .NET Desktop Runtime 8 | microsoft | 1 | dotnet-8.0-runtime | dotnet.microsoft.com | Necessário para rodar apps de desktop feitos em .NET 8. | Required to run desktop apps built on .NET 8.
Microsoft.DotNet.DesktopRuntime.9 | .NET Desktop Runtime 9 | microsoft | 1 | dotnet-9.0-runtime | dotnet.microsoft.com | Necessário para rodar apps de desktop feitos em .NET 9. | Required to run desktop apps built on .NET 9.
Microsoft.Sysinternals.Autoruns | Autoruns | microsoft | 0 | AutoRuns |  | Mostra tudo que inicia com o Windows e deixa desativar. | Shows everything that starts with Windows and lets you disable it.
CodingWondersSoftware.DISMTools.Stable | DISMTools | microsoft | 1 | dismtools |  | Interface gráfica para o DISM: edita e repara imagens do Windows. | GUI for DISM: edit and repair Windows images.
Nlitesoft.NTLite | NTLite | microsoft | 0 | ntlite-free | ntlite.com | Personaliza e enxuga imagens de instalação do Windows. | Customizes and slims down Windows install images.
Microsoft.NuGet | NuGet | microsoft | 1 | NuGet.CommandLine | nuget.org | Gerenciador de pacotes do .NET pela linha de comando. | Command-line package manager for .NET.
Microsoft.OneDrive | OneDrive | microsoft | 0 | onedrive |  | Armazenamento na nuvem da Microsoft, integrado ao Windows. | Microsoft's cloud storage, integrated with Windows.
Microsoft.PowerShell | PowerShell 7 | microsoft | 1 | powershell-core | url:https://github.com/PowerShell.png?size=128 | Versão moderna e multiplataforma do PowerShell. | Modern, cross-platform version of PowerShell.
Microsoft.PowerToys | PowerToys | microsoft | 1 | powertoys |  | Utilitários da Microsoft: FancyZones, PowerToys Run, seletor de cor e mais. | Microsoft utilities: FancyZones, PowerToys Run, color picker and more.
Microsoft.Sysinternals.ProcessExplorer | Process Explorer | microsoft | 0 | procexp |  | Gerenciador de tarefas avançado da Sysinternals. | Advanced task manager from Sysinternals.
Microsoft.Sysinternals.ProcessMonitor | Process Monitor | microsoft | 0 | procmon |  | Monitora em tempo real arquivos, registro e processos. | Real-time monitor for files, registry and processes.
Microsoft.Sysinternals.PsTools | PsTools | microsoft | 0 | pstools |  | Ferramentas de linha de comando para administrar PCs locais e remotos. | Command-line tools to manage local and remote PCs.
Microsoft.Sysinternals.RDCMan | RDCMan | microsoft | 0 | rdcman |  | Gerencia várias conexões de área de trabalho remota. | Manages many remote desktop connections.
Microsoft.Sysinternals.TCPView | TCPView | microsoft | 0 | TcpView |  | Lista em tempo real as conexões de rede de cada programa. | Lists every program's network connections in real time.
Microsoft.VCRedist.2005.x86 | Visual C++ 2005 (32 bits) | microsoft | 0 | vcredist2005 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2005.x64 | Visual C++ 2005 (64 bits) | microsoft | 0 | vcredist2005 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2008.x86 | Visual C++ 2008 (32 bits) | microsoft | 0 | vcredist2008 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2008.x64 | Visual C++ 2008 (64 bits) | microsoft | 0 | vcredist2008 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2010.x86 | Visual C++ 2010 (32 bits) | microsoft | 0 | vcredist2010 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2010.x64 | Visual C++ 2010 (64 bits) | microsoft | 0 | vcredist2010 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2012.x86 | Visual C++ 2012 (32 bits) | microsoft | 0 | vcredist2012 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2012.x64 | Visual C++ 2012 (64 bits) | microsoft | 0 | vcredist2012 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2013.x86 | Visual C++ 2013 (32 bits) | microsoft | 0 | vcredist2013 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.VCRedist.2013.x64 | Visual C++ 2013 (64 bits) | microsoft | 0 | vcredist2013 |  | Bibliotecas antigas do Visual C++ que jogos e programas mais velhos ainda pedem. | Older Visual C++ libraries that older games and programs still ask for.
Microsoft.DirectX | DirectX (runtime antigo) | microsoft | 0 | directx | microsoft.com | Arquivos do DirectX 9/10 (d3dx9, xinput1_3) que jogos antigos procuram. | DirectX 9/10 files (d3dx9, xinput1_3) that older games look for.
Microsoft.XNARedist | XNA Framework 4.0 | microsoft | 0 | xna | microsoft.com | Necessário para jogos indie feitos em XNA (Terraria, Stardew antigo e outros). | Needed by indie games built on XNA (Terraria, older Stardew and others).
CreativeTechnology.OpenAL | OpenAL | microsoft | 0 | openal | openal.org | Biblioteca de áudio 3D que alguns jogos exigem para ter som. | 3D audio library some games need to play sound.
Nvidia.PhysX | NVIDIA PhysX | games | 0 | physx.legacy | nvidia.com | Física da NVIDIA que alguns jogos antigos exigem para abrir. | NVIDIA physics that some older games need to start.
Microsoft.VCRedist.2015+.x86 | Visual C++ 2015-2022 (32 bits) | microsoft | 0 | vcredist2015 |  | Bibliotecas do Visual C++ que muitos programas e jogos 32 bits exigem. | Visual C++ libraries that many 32-bit programs and games need.
Microsoft.VCRedist.2015+.x64 | Visual C++ 2015-2022 (64 bits) | microsoft | 0 | vcredist2015 |  | Bibliotecas do Visual C++ que muitos programas e jogos 64 bits exigem. | Visual C++ libraries that many 64-bit programs and games need.
Microsoft.WindowsTerminal | Windows Terminal | microsoft | 1 | microsoft-windows-terminal | url:https://raw.githubusercontent.com/microsoft/terminal/main/res/terminal/images/Square44x44Logo.targetsize-96.png | Terminal moderno com abas para PowerShell, CMD e WSL. | Modern tabbed terminal for PowerShell, CMD and WSL.
AIMP.AIMP | AIMP | multimedia | 0 | aimp | aimp.ru | Player de música leve com equalizador e suporte a muitos formatos. | Lightweight music player with an equalizer and wide format support.
Audacity.Audacity | Audacity | multimedia | 1 | audacity | audacityteam.org | Grava e edita áudio de forma simples. | Records and edits audio, simply.
calibre.calibre | Calibre | multimedia | 1 | calibre | calibre-ebook.com | Organiza, converte e lê e-books. | Organizes, converts and reads e-books.
Deezer.Deezer | Deezer | multimedia | 0 | deezer | deezer.com | Streaming de música, podcasts e playlists. | Streaming for music, podcasts and playlists.
File-New-Project.EarTrumpet | EarTrumpet | multimedia | 1 | eartrumpet |  | Controle de volume por app direto na bandeja do Windows. | Per-app volume control right in the Windows tray.
Gyan.FFmpeg | FFmpeg | multimedia | 1 | ffmpeg | ffmpeg.org | Ferramenta de linha de comando para converter e editar áudio e vídeo. | Command-line tool to convert and edit audio and video.
AdrienAllard.FileConverter | File Converter | multimedia | 1 | file-converter | file-converter.io | Converte áudio, vídeo e imagens pelo botão direito do mouse. | Converts audio, video and images from the right-click menu.
PeterPawlowski.foobar2000 | foobar2000 | multimedia | 0 | foobar2000 | foobar2000.org | Player de áudio leve e muito personalizável. | Lightweight, highly customizable audio player.
HandBrake.HandBrake | HandBrake | multimedia | 1 | handbrake | handbrake.fr | Converte e comprime vídeos para outros formatos. | Converts and compresses videos to other formats.
DuongDieuPhap.ImageGlass | ImageGlass | multimedia | 1 | imageglass | imageglass.org | Visualizador de imagens leve e moderno. | Lightweight, modern image viewer.
IrfanSkiljan.IrfanView | IrfanView | multimedia | 0 | IrfanView | irfanview.com | Visualizador de imagens rápido, com conversão em lote. | Fast image viewer with batch conversion.
Apple.iTunes | iTunes | multimedia | 0 | iTunes | apple.com | Player e loja da Apple, útil para sincronizar iPhone e iPad. | Apple's player and store, useful to sync iPhone and iPad.
CodecGuide.K-LiteCodecPack.Standard | K-Lite Codec Pack | multimedia | 0 | k-litecodecpack-standard |  | Pacote de codecs para abrir praticamente qualquer vídeo ou áudio. | Codec pack to play almost any video or audio.
clsid2.mpc-hc | MPC-HC | multimedia | 1 | mpc-hc-clsid2 | mpc-hc.org | Player de vídeo clássico, leve e rápido. | Classic, lightweight and fast video player.
mpc-qt.mpc-qt | mpc-qt | multimedia | 1 | mpc-qt | mpc-qt.github.io | Player de vídeo com visual do MPC-HC e motor do mpv. | Video player with an MPC-HC look and an mpv engine.
shinchiro.mpv | mpv | multimedia | 1 |  | mpv.io | Player de vídeo minimalista e potente, controlado pelo teclado. | Minimal, powerful keyboard-driven video player.
nomacs.nomacs | nomacs | multimedia | 1 | nomacs | nomacs.org | Visualizador de imagens rápido com edições básicas. | Fast image viewer with basic editing.
Spotify.Spotify | Spotify | multimedia | 0 | spotify | spotify.com | Streaming de música e podcasts. | Music and podcast streaming.
Stremio.Stremio | Stremio | multimedia | 0 | stremio | stremio.com | Central de filmes e séries com complementos para várias fontes. | Hub for movies and shows with add-ons for many sources.
VideoLAN.VLC | VLC | multimedia | 1 | vlc | videolan.org | Player que abre praticamente qualquer vídeo ou áudio. | Plays almost any video or audio file.
yt-dlp.yt-dlp | yt-dlp | multimedia | 1 | yt-dlp |  | Baixa vídeos e áudios de sites pela linha de comando. | Downloads video and audio from websites via command line.
Adobe.CreativeCloud | Adobe Creative Cloud | creative | 0 |  | adobe.com | Central da Adobe para instalar Photoshop, Premiere, Illustrator e outros (assinatura). | Adobe's hub to install Photoshop, Premiere, Illustrator and more (subscription).
BlenderFoundation.Blender | Blender | creative | 1 | blender | blender.org | Suíte 3D completa: modelagem, animação, render e edição de vídeo. | Full 3D suite: modeling, animation, rendering and video editing.
Canva.Canva | Canva | creative | 0 |  | canva.com | Design fácil para posts, apresentações e vídeos, com milhares de modelos. | Easy design for posts, presentations and videos, with thousands of templates.
ByteDance.CapCut | CapCut | creative | 0 |  | capcut.com | Editor de vídeo fácil, com efeitos, legendas automáticas e modelos. | Easy video editor with effects, auto captions and templates.
Elgato.StreamDeck | Elgato Stream Deck | creative | 0 | streamdeck | elgato.com | Software para configurar os botões e atalhos do Stream Deck. | Software to set up Stream Deck keys and shortcuts.
Figma.Figma | Figma | creative | 0 | figma | figma.com | Design de interfaces e protótipos colaborativos. | Collaborative interface design and prototyping.
GIMP.GIMP.3 | GIMP | creative | 1 | gimp | www.gimp.org/ | Editor de imagens livre e avançado, alternativa ao Photoshop. | Free, advanced image editor and Photoshop alternative.
Inkscape.Inkscape | Inkscape | creative | 1 | InkScape |  | Editor de ilustrações vetoriais (SVG), alternativa ao Illustrator. | Vector illustration (SVG) editor, an Illustrator alternative.
KDE.Kdenlive | Kdenlive | creative | 1 | kdenlive | kdenlive.org | Editor de vídeo livre com várias trilhas e efeitos. | Free multi-track video editor with effects.
KDE.Krita | Krita | creative | 1 | krita | krita.org | Programa de pintura digital e ilustração. | Digital painting and illustration program.
OBSProject.OBSStudio | OBS Studio | creative | 1 | obs-studio | obsproject.com | Gravação de tela e transmissão ao vivo, padrão dos streamers. | Screen recording and live streaming, the streamer standard.
dotPDN.PaintDotNet | Paint.NET | creative | 0 | paint.net | getpaint.net | Editor de imagens simples e rápido, com camadas e efeitos. | Simple, fast image editor with layers and effects.
ShareX.ShareX | ShareX | creative | 1 | sharex | getsharex.com | Capturas e gravações de tela com edição e upload automático. | Screenshots and screen recordings with editing and auto upload.
Streamlabs.Streamlabs | Streamlabs Desktop | creative | 1 | streamlabs-obs | streamlabs.com | App de live baseado no OBS, com alertas, temas e widgets prontos. | OBS-based streaming app with ready-made alerts, themes and widgets.
Famatech.AdvancedIPScanner | Advanced IP Scanner | protools | 0 | advanced-ip-scanner | advanced-ip-scanner.com | Encontra os dispositivos da sua rede local. | Finds the devices on your local network.
angryziber.AngryIPScanner | Angry IP Scanner | protools | 1 | angryip | angryip.org | Scanner de IPs e portas rápido e multiplataforma. | Fast, cross-platform IP and port scanner.
Maxon.CinebenchR23 | Cinebench R23 | protools | 0 |  | maxon.net | Benchmark que mede o desempenho do processador. | Benchmark that measures CPU performance.
CPUID.CPU-Z | CPU-Z | protools | 0 | cpu-z | cpuid.com | Mostra detalhes do processador, placa-mãe e memória. | Shows details about your CPU, motherboard and memory.
Wagnardsoft.DisplayDriverUninstaller | Display Driver Uninstaller | protools | 1 | ddu | wagnardsoft.com | Remove por completo drivers de vídeo NVIDIA, AMD e Intel. | Completely removes NVIDIA, AMD and Intel display drivers.
Rem0o.FanControl | FanControl | protools | 0 | fancontrol | getfancontrol.com | Controla as ventoinhas do PC com curvas personalizadas. | Controls your PC fans with custom curves.
TechPowerUp.GPU-Z | GPU-Z | protools | 0 | gpu-z | techpowerup.com | Mostra detalhes e sensores da placa de vídeo. | Shows graphics card details and sensors.
gerardog.gsudo | gsudo | protools | 1 | gsudo |  | Comando sudo para Windows: roda como administrador no terminal. | sudo for Windows: run as admin from the terminal.
REALiX.HWiNFO | HWiNFO | protools | 0 | hwinfo | hwinfo.com | Informações e sensores detalhados de todo o hardware. | Detailed info and sensors for all your hardware.
CPUID.HWMonitor | HWMonitor | protools | 0 | hwmonitor | cpuid.com | Monitora temperaturas, voltagens e ventoinhas. | Monitors temperatures, voltages and fans.
WerWolv.ImHex | ImHex | protools | 1 | imhex |  | Editor hexadecimal avançado para engenharia reversa. | Advanced hex editor for reverse engineering.
Guru3D.Afterburner | MSI Afterburner | protools | 0 | msiafterburner | msi.com | Overclock e monitoramento da placa de vídeo, com overlay nos jogos. | GPU overclocking and monitoring with an in-game overlay.
Insecure.Nmap | Nmap | protools | 1 | nmap | nmap.org | Scanner de rede e de portas para auditoria de segurança. | Network and port scanner for security auditing.
PuTTY.PuTTY | PuTTY | protools | 1 | putty |  | Cliente SSH e Telnet clássico. | Classic SSH and Telnet client.
Rufus.Rufus | Rufus | protools | 1 | rufus | rufus.ie | Cria pendrives bootáveis a partir de ISOs. | Creates bootable USB drives from ISOs.
Piriform.Speccy | Speccy | protools | 0 | speccy | ccleaner.com | Resumo do hardware e das temperaturas do PC. | Summary of your PC's hardware and temperatures.
WinsiderSS.SystemInformer | System Informer | protools | 1 | systeminformer | systeminformer.com | Monitor de processos e recursos avançado e livre. | Advanced, free process and resource monitor.
Ventoy.Ventoy | Ventoy | protools | 1 | ventoy | ventoy.net | Pendrive bootável com várias ISOs, é só copiar os arquivos. | Bootable USB with many ISOs; just copy the files over.
WinSCP.WinSCP | WinSCP | protools | 1 | winscp | winscp.net | Transfere arquivos por SFTP, FTP e SCP. | Transfers files over SFTP, FTP and SCP.
WiresharkFoundation.Wireshark | Wireshark | protools | 1 | wireshark | wireshark.org | Captura e analisa o tráfego de rede. | Captures and analyzes network traffic.
Jellyfin.JellyfinMediaPlayer | Jellyfin Media Player | selfhosted | 1 | jellyfin-media-player | jellyfin.org | Player para assistir à sua biblioteca do servidor Jellyfin. | Player to watch your library from a Jellyfin server.
Jellyfin.Server | Jellyfin Server | selfhosted | 1 | jellyfin | jellyfin.org | Servidor de mídia livre para filmes, séries e músicas. | Free media server for movies, shows and music.
XBMCFoundation.Kodi | Kodi | selfhosted | 1 | kodi | kodi.tv | Central de mídia para TV e PC, com muitos complementos. | Media center for TV and PC with many add-ons.
LocalSend.LocalSend | LocalSend | selfhosted | 1 | localsend.install | localsend.org | Envia arquivos entre aparelhos na mesma rede, sem internet. | Sends files between devices on the same network, no internet needed.
MoonlightGameStreamingProject.Moonlight | Moonlight | selfhosted | 1 | moonlight-qt | moonlight-stream.org | Cliente para jogar por streaming a partir do seu PC com Sunshine. | Client to stream games from your PC running Sunshine.
Netbird.Netbird | NetBird | selfhosted | 1 | netbird | netbird.io | Rede privada mesh open source baseada em WireGuard. | Open-source mesh private network based on WireGuard.
Nextcloud.NextcloudDesktop | Nextcloud Desktop | selfhosted | 1 | nextcloud-client | nextcloud.com | Sincroniza arquivos com o seu servidor Nextcloud. | Syncs files with your Nextcloud server.
Plex.Plex | Plex | selfhosted | 0 | plex | plex.tv | App para assistir às mídias do seu servidor Plex. | App to watch media from your Plex server.
Plex.PlexMediaServer | Plex Media Server | selfhosted | 0 | plexmediaserver | plex.tv | Servidor que organiza e transmite seus filmes, séries e músicas. | Server that organizes and streams your movies, shows and music.
LizardByte.Sunshine | Sunshine | selfhosted | 1 | sunshine | app.lizardbyte.dev | Servidor de streaming de jogos do seu PC para o Moonlight. | Game streaming host from your PC to Moonlight.
Syncthing.Syncthing | Syncthing | selfhosted | 1 | syncthing | syncthing.net | Sincroniza pastas entre aparelhos direto, sem nuvem. | Syncs folders directly between devices, no cloud.
GermanCoding.SyncTrayzor | SyncTrayzor | selfhosted | 1 | synctrayzor |  | Ícone na bandeja e interface para o Syncthing no Windows. | Tray icon and interface for Syncthing on Windows.
7zip.7zip | 7-Zip | utilities | 1 | 7zip | url:https://www.7-zip.org/7ziplogo.png | Compacta e extrai arquivos ZIP, RAR, 7z e muitos outros. | Compresses and extracts ZIP, RAR, 7z and many more.
amir1376.ABDownloadManager | AB Download Manager | utilities | 1 | ab-download-manager | abdownloadmanager.com | Gerenciador de downloads livre que acelera e organiza baixas. | Free download manager that speeds up and organizes downloads.
AnyDesk.AnyDesk | AnyDesk | utilities | 0 | anydesk | anydesk.com | Acesso remoto rápido a outros computadores. | Fast remote access to other computers.
AutoHotkey.AutoHotkey | AutoHotkey | utilities | 1 | autohotkey | autohotkey.com | Cria atalhos e automações de teclado e mouse com scripts. | Creates keyboard and mouse shortcuts and automations with scripts.
Blur009.BlurAutoClicker | BlurAutoClicker | utilities | 1 |  |  | Auto clicker simples com intervalo configurável. | Simple auto clicker with an adjustable interval.
Klocman.BulkCrapUninstaller | Bulk Crap Uninstaller | utilities | 1 | bulk-crap-uninstaller |  | Desinstala vários programas de uma vez e limpa as sobras. | Uninstalls many programs at once and cleans leftovers.
Corsair.iCUE.5 | Corsair iCUE | utilities | 0 | icue | corsair.com | Configura RGB, ventoinhas e periféricos da Corsair. | Sets up RGB, fans and Corsair peripherals.
CrystalDewWorld.CrystalDiskInfo | CrystalDiskInfo | utilities | 1 | crystaldiskinfo | crystalmark.info | Mostra a saúde e a temperatura de HDs e SSDs. | Shows the health and temperature of HDDs and SSDs.
CrystalDewWorld.CrystalDiskMark | CrystalDiskMark | utilities | 1 | crystaldiskmark | crystalmark.info | Mede a velocidade de leitura e gravação dos discos. | Measures disk read and write speed.
Deskflow.Deskflow | Deskflow | utilities | 1 | deskflow |  | Usa um só teclado e mouse em vários computadores. | Shares one keyboard and mouse across several computers.
Dropbox.Dropbox | Dropbox | utilities | 0 | dropbox | dropbox.com | Armazenamento e sincronização de arquivos na nuvem. | Cloud file storage and sync.
voidtools.Everything | Everything | utilities | 0 | Everything | voidtools.com | Encontra qualquer arquivo do PC na hora, pelo nome. | Finds any file on your PC instantly by name.
flux.flux | f.lux | utilities | 0 | f.lux | justgetflux.com | Ajusta a cor da tela conforme a hora do dia para cansar menos a vista. | Adjusts screen color by time of day to ease eye strain.
FilesCommunity.Files | Files | utilities | 1 | files | files.community | Gerenciador de arquivos moderno com abas, alternativa ao Explorer. | Modern tabbed file manager, an Explorer alternative.
Flow-Launcher.Flow-Launcher | Flow Launcher | utilities | 1 | flow-launcher | flowlauncher.com | Busca rápida de apps e arquivos pelo teclado, com plugins. | Quick keyboard launcher for apps and files, with plugins.
SoftDeluxe.FreeDownloadManager | Free Download Manager | utilities | 0 | FreeDownloadManager | freedownloadmanager.org | Gerenciador de downloads gratuito que acelera e retoma downloads. | Free download manager that speeds up and resumes downloads.
glzr-io.glazewm | GlazeWM | utilities | 1 | glazewm |  | Gerenciador de janelas lado a lado (tiling) para Windows. | Tiling window manager for Windows.
Google.GoogleDrive | Google Drive | utilities | 0 | googledrive | google.com | Sincroniza arquivos com o Google Drive. | Syncs files with Google Drive.
MHNexus.HxD | HxD | utilities | 0 | HxD |  | Editor hexadecimal rápido para arquivos, discos e memória. | Fast hex editor for files, disks and memory.
Tonec.InternetDownloadManager | Internet Download Manager | utilities | 0 | internet-download-manager |  | Gerenciador de downloads pago e popular (IDM). | Popular paid download manager (IDM).
sylikc.JPEGView | JPEGView | utilities | 1 | jpegview |  | Visualizador de imagens minimalista e muito rápido. | Minimal, very fast image viewer.
rocksdanister.LivelyWallpaper | Lively Wallpaper | utilities | 1 | lively |  | Papéis de parede animados e interativos na área de trabalho. | Animated and interactive desktop wallpapers.
Logitech.GHUB | Logitech G HUB | utilities | 0 | lghub | logitechg.com | Configura mouses, teclados e headsets gamer da Logitech. | Sets up Logitech gaming mice, keyboards and headsets.
MiniTool.PartitionWizard.Free | MiniTool Partition Wizard | utilities | 0 | partitionwizard | partitionwizard.com | Cria, redimensiona e gerencia partições de disco. | Creates, resizes and manages disk partitions.
rcmaehl.MSEdgeRedirect | MSEdgeRedirect | utilities | 1 | msedgeredirect |  | Abre no seu navegador padrão os links que o Windows força no Edge. | Opens links Windows forces into Edge in your default browser.
M2Team.NanaZip | NanaZip | utilities | 1 | nanazip | nanazip.org | Versão moderna do 7-Zip integrada ao menu do Windows 11. | Modern 7-Zip fork integrated with the Windows 11 menu.
Nilesoft.Shell | Nilesoft Shell | utilities | 1 | nilesoft-shell | nilesoft.org | Personaliza o menu do botão direito do Windows. | Customizes the Windows right-click menu.
TechPowerUp.NVCleanstall | NVCleanstall | utilities | 0 |  | techpowerup.com | Instala o driver NVIDIA só com os componentes que você quer. | Installs the NVIDIA driver with only the parts you want.
XP8CLZL93F5Z4P | NVIDIA App | utilities | 0 | nvidia-app | nvidia.com | App da NVIDIA para drivers, ajustes de jogos e gravação. | NVIDIA's app for drivers, game settings and recording.
xM4ddy.OFGB | OFGB | utilities | 1 | ofgb |  | Desativa os anúncios espalhados pelo Windows 11. | Turns off the ads scattered around Windows 11.
OPAutoClicker.OPAutoClicker | OP Auto Clicker | utilities | 0 | autoclicker |  | Auto clicker com cliques em posição fixa ou no cursor. | Auto clicker for a fixed spot or the cursor.
OpenRGB.OpenRGB | OpenRGB | utilities | 1 | openrgb | openrgb.org | Controla o RGB de várias marcas num app só, sem bloatware. | Controls RGB from many brands in one app, without bloat.
Parsec.Parsec | Parsec | utilities | 0 | parsec | parsec.app | Acesso remoto e jogo em streaming com baixa latência. | Low-latency remote access and game streaming.
Giorgiotani.Peazip | PeaZip | utilities | 1 | peazip | peazip.github.io | Compactador de arquivos livre com suporte a muitos formatos. | Free file archiver supporting many formats.
Fleex255.PolicyPlus | Policy Plus | utilities | 1 |  |  | Editor de Política de Grupo que funciona até no Windows Home. | Group Policy editor that even works on Windows Home.
BitSum.ProcessLasso | Process Lasso | utilities | 0 | plasso | bitsum.com | Ajusta prioridades de processos para o PC não travar. | Tunes process priorities to keep the PC responsive.
Proton.ProtonDrive | Proton Drive | utilities | 1 | protondrive | proton.me | Armazenamento na nuvem criptografado da Proton. | Proton's encrypted cloud storage.
qBittorrent.qBittorrent | qBittorrent | utilities | 1 | qbittorrent | qbittorrent.org | Cliente BitTorrent livre e sem anúncios. | Free, ad-free BitTorrent client.
RazerInc.RazerInstaller.Synapse4 | Razer Synapse | utilities | 0 | razer-synapse-4 | razer.com | Configura periféricos e iluminação da Razer. | Sets up Razer peripherals and lighting.
RevoUninstaller.RevoUninstaller | Revo Uninstaller | utilities | 0 | revo-uninstaller | www.revouninstaller.com | Desinstala programas e remove as sobras no registro e em pastas. | Uninstalls programs and removes leftover files and registry keys.
WhirlwindFX.SignalRgb | SignalRGB | utilities | 0 |  | signalrgb.com | Sincroniza o RGB de vários periféricos e marcas. | Syncs RGB across many peripherals and brands.
GlennDelahoy.SnappyDriverInstallerOrigin | Snappy Driver Installer Origin | utilities | 1 | sdio | glenn.delahoy.com | Encontra e instala drivers, até offline. | Finds and installs drivers, even offline.
StartIsBack.StartAllBack | StartAllBack | utilities | 0 | StartAllBack | startallback.com | Traz de volta o menu Iniciar e a barra de tarefas clássicos. | Brings back the classic Start menu and taskbar.
SteelSeries.GG | SteelSeries GG | utilities | 0 | steelseries-engine | steelseries.com | Configura periféricos SteelSeries e o áudio Sonar. | Sets up SteelSeries peripherals and Sonar audio.
TeamViewer.TeamViewer | TeamViewer | utilities | 0 | teamviewer | teamviewer.com | Acesso e suporte remoto a outros computadores. | Remote access and support for other computers.
GlavSoft.TightVNC | TightVNC | utilities | 1 | tightvnc | tightvnc.com | Servidor e visualizador VNC para controle remoto. | VNC server and viewer for remote control.
Ghisler.TotalCommander | Total Commander | utilities | 0 | TotalCommander |  | Gerenciador de arquivos clássico com dois painéis. | Classic dual-pane file manager.
CharlesMilette.TranslucentTB | TranslucentTB | utilities | 1 | translucenttb | translucenttb.github.io | Deixa a barra de tarefas transparente ou com desfoque. | Makes the taskbar transparent or blurred.
JAMSoftware.TreeSize.Free | TreeSize Free | utilities | 0 | treesizefree | jam-software.com | Mostra quais pastas ocupam mais espaço no disco. | Shows which folders take up the most disk space.
Devolutions.UniGetUI | UniGetUI | utilities | 1 | wingetui | devolutions.net | Interface gráfica para winget, Chocolatey, Scoop e outros. | Graphical interface for winget, Chocolatey, Scoop and more.
Oracle.VirtualBox | VirtualBox | utilities | 1 | virtualbox | virtualbox.org | Cria máquinas virtuais para rodar outros sistemas. | Creates virtual machines to run other systems.
WinDirStat.WinDirStat | WinDirStat | utilities | 1 | windirstat | windirstat.net | Mapa visual do uso do disco para achar arquivos grandes. | Visual map of disk usage to find big files.
RARLab.WinRAR | WinRAR | utilities | 0 | winrar | win-rar.com | Compactador clássico de arquivos RAR e ZIP. | Classic RAR and ZIP archiver.
WiseCleaner.WiseProgramUninstaller | Wise Program Uninstaller | utilities | 0 |  | wisecleaner.com | Desinstalador gratuito com remoção forçada e limpeza de sobras. | Free uninstaller with forced removal and leftover cleanup.
AntibodySoftware.WizTree | WizTree | utilities | 0 | wiztree | wiztreefree.com | Analisa o espaço em disco de forma muito rápida. | Analyzes disk space very quickly.
AgileBits.1Password | 1Password | security | 0 | 1password | 1password.com/downloads | Gerenciador de senhas pago, completo e fácil de usar. | Paid, full-featured and easy-to-use password manager.
Bitwarden.Bitwarden | Bitwarden | security | 1 | bitwarden | bitwarden.com | Gerenciador de senhas open source com plano gratuito. | Open-source password manager with a free plan.
Cloudflare.Warp | Cloudflare WARP | security | 0 | warp | one.one.one.one | Conexão mais privada com o DNS 1.1.1.1 e a rede da Cloudflare. | More private connection with 1.1.1.1 DNS and Cloudflare's network.
ente-io.auth-desktop | Ente Auth | security | 1 | ente-auth | ente.io | Códigos de verificação em duas etapas com backup criptografado. | Two-factor codes with encrypted backup.
KeePassXCTeam.KeePassXC | KeePassXC | security | 1 | keepassxc | keepassxc.org | Gerenciador de senhas offline, com cofre num arquivo local. | Offline password manager with a local vault file.
Malwarebytes.Malwarebytes | Malwarebytes | security | 0 | malwarebytes | malwarebytes.com | Encontra e remove malware, adware e outras ameaças. | Finds and removes malware, adware and other threats.
MullvadVPN.MullvadVPN | Mullvad VPN | security | 1 | mullvad-app | mullvad.net | VPN paga focada em privacidade, sem e-mail nem cadastro. | Paid privacy-focused VPN with no email or sign-up.
OpenVPNTechnologies.OpenVPNConnect | OpenVPN Connect | security | 0 | openvpn-connect | openvpn.net | Cliente oficial para conectar em VPNs OpenVPN. | Official client to connect to OpenVPN VPNs.
Proton.ProtonAuthenticator | Proton Authenticator | security | 1 | protonauth | proton.me | Códigos de verificação em duas etapas com sincronização criptografada. | Two-factor codes with encrypted sync.
Proton.ProtonPass | Proton Pass | security | 1 | protonpass | proton.me | Gerenciador de senhas da Proton com aliases de e-mail. | Proton's password manager with email aliases.
Proton.ProtonVPN | Proton VPN | security | 1 | protonvpn | protonvpn.com | VPN da Proton com plano gratuito e sem limite de dados. | Proton's VPN with a free plan and no data cap.
Henry++.simplewall | simplewall | security | 1 | simplewall |  | Firewall simples que controla quais apps acessam a internet. | Simple firewall that controls which apps reach the internet.
Tailscale.Tailscale | Tailscale | security | 0 | tailscale | tailscale.com | Rede privada (VPN mesh) entre seus aparelhos, fácil de configurar. | Easy private mesh VPN between your devices.
WireGuard.WireGuard | WireGuard | security | 1 | wireguard | wireguard.com | Cliente da VPN WireGuard, moderna e rápida. | Client for WireGuard, a modern and fast VPN.
'@
}
