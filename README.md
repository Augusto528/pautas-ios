# Pautas

App de partitura para iPad. Você escreve com o Apple Pencil e o Pautas transforma os traços em notação musical editável, que pode ser tocada, impressa e exportada. Funciona sem internet.

Requer iPadOS 18 ou mais novo.

## Instalar pelo Windows, sem Mac

O arquivo `Pautas.ipa` fica na página de [Releases](https://github.com/Augusto528/pautas-ios/releases). Ele não é assinado, porque isso exige uma conta paga da Apple. O programa Sideloadly assina com o seu Apple ID na hora de instalar.

1. No PC, instale as versões **web** do [iTunes](https://www.apple.com/itunes/download/win64) e do iCloud. O link do iCloud está na página do Sideloadly. Se já tiver as versões da Microsoft Store, desinstale antes.
2. Baixe o [Sideloadly](https://sideloadly.io) somente do site oficial e instale.
3. Ligue o iPad ao PC com o cabo, desbloqueie e toque em **Confiar**.
4. Arraste o `Pautas.ipa` para o Sideloadly, escolha o iPad, informe o Apple ID e clique em **Start**. Se preferir, use um Apple ID secundário.
5. No iPad, abra **Ajustes > Geral > VPN e Gerenciamento de Dispositivo**, toque no seu Apple ID e em **Confiar**.
6. Em **Ajustes > Privacidade e Segurança > Modo de Desenvolvedor**, ligue a chave e reinicie. Essa opção pode aparecer só depois da primeira instalação.

Com Apple ID gratuito o app **para de abrir depois de 7 dias**. Instale de novo por cima, com o mesmo Apple ID e sem apagar o app, e as partituras continuam lá. O Sideloadly também renova sozinho quando o PC está ligado e encontra o iPad. Uma conta paga da Apple (US$ 99 por ano) estende o prazo para um ano e permite usar o TestFlight.

As partituras ficam no app Arquivos, em **No Meu iPad > Pautas**. Faça uma cópia antes de desinstalar.

## Usar

- **Escrever:** escolha o lápis na barra da esquerda e escreva sobre a pauta. Depois de uma pausa curta, os traços viram notação. Os que o app não entender ficam em laranja, e você pode dizer o que são para ele aprender a sua letra.
- **Treinar com minha letra** (na biblioteca, área separada das partituras): copie as figuras pedidas, inclusive colcheias ligadas, acordes, pontos e pausas. Com umas três rodadas, o app ajusta o reconhecedor à sua letra dentro do próprio iPad e mostra quantas amostras acertava antes e quantas acerta depois. O botão para usar ou não o ajuste fica ali mesmo. "Exportar amostras" gera um arquivo sem o seu nome, que pode ser usado no treino geral.
- **Rolar e ampliar:** um dedo rola, dois dedos ampliam. Em *Mais > Escrita à mão* dá para escrever também com o dedo.
- **Editar:** toque numa nota para selecionar e arraste para cima ou para baixo para mudar a altura. Segure e arraste para selecionar uma área. A barra de baixo muda duração, acidentes, articulações, dinâmica, ligaduras, quiálteras e textos.
- **Inserir sem escrever à mão:** a ferramenta *Inserir nota* coloca a figura escolhida onde você tocar.
- **Borracha:** na barra lateral, ou com o toque duplo ou aperto do Apple Pencil. Apaga só o que você toca: nota, clave, barra, acidente, ponto, ligadura, dinâmica e os demais sinais. Rabiscar com a caneta sobre o sinal também apaga. A clave e a fórmula do começo voltam ao padrão do instrumento e a 4/4, porque a partitura precisa delas.
- **Claves, armaduras e fórmulas no meio da partitura:** escreva a clave em qualquer lugar do compasso, até entre duas notas. Tocar numa clave abre a alteração: tipo, linha da nota de referência, oitava e posição no compasso, ou remover. Tocar na armadura ou na fórmula abre as opções daquele compasso. As notas já escritas mantêm o som.
- **Letra:** selecione a primeira nota e use *Texto > Letra*. Separe as sílabas com hífen (`ca-mi-nho`) e use `_` para prolongar. Cabem quatro estrofes.
- **Corrigir a leitura:** logo depois de escrever, toque em *Reconheci errado?*, marque os traços e diga o que eram. A nota certa entra no lugar e o traço vira exemplo da sua letra. Para traços em laranja, que o app não entendeu, o botão é *O que é?*.
- **Cifras:** escreva acima da pauta, com letras maiúsculas: `C`, `F#`, `Bb`, `Am7`, `C7M`, `B°`, `G/B`. A cifra vai para a nota logo abaixo ou, em compasso vazio, para o tempo mais próximo. O resto da cifra pode vir depois, ao lado: `Am` e então `7`. Cabem quantas quiser no compasso, na ordem em que você escreve. Escrever por cima troca, e rabiscar apaga. Para tipos mais longos, como `F#m7(b5)`, selecione a nota e use *Texto > Cifra*.
- **Mais compassos:** o botão **+** depois da última barra acrescenta 4 compassos. Segure para escolher 1, 4, 8 ou 16.
- **Apojaturas:** *Apojatura* fica no menu ao lado das articulações.
- **Sons reais:** em *Partes visíveis*, quando há instrumento transpositor. O PDF das partes sai sempre como o músico lê.
- **Compasso:** o botão da régua muda fórmula, armadura, clave, andamento, barras, repetições e casas do compasso do cursor.
- **Espaço para escrever:** enquanto o compasso não estiver completo, sobra lugar depois da última figura para escrever o resto. Uma figura que passe um pouco da barra volta para o compasso, se couber nele. Para abrir mais, use *Largura extra para escrever* no botão da régua.
- **Transpor:** *Mais > Transpor partitura* muda notas, armaduras e cifras de todas as partes, até uma oitava para cima ou para baixo.
- **Repetições e finais:** no botão da régua ficam repetição, casas, segno, coda, *Fine*, D.C. e D.S. Depois de um D.C. ou D.S. não se repete mais nada e vale a última casa.
- **Anacruse:** ligue *Compasso incompleto* no botão da régua e escolha quantos tempos ele tem.
- **Tocar:** botões no alto. No menu do metrônomo ficam a velocidade, a contagem antes de tocar, as cifras (tocadas ao piano), tocar a partir do cursor e tocar ou repetir só o que está selecionado.
- **Compartilhar:** o botão de compartilhar gera PDF, MusicXML, MIDI ou WAV e abre a folha do iPad, com WhatsApp, e-mail e os outros apps instalados. O MIDI não leva as cifras.
- **Entre iPad e Android, com uma pasta:** na biblioteca, *Enviar > Escolher partituras* grava um arquivo MusicXML por partitura na pasta que você escolher, como uma do Google Drive. No outro aparelho, *Importar* abre a mesma pasta e aceita vários arquivos de uma vez. *Enviar > Todas em um arquivo ZIP* leva tudo de uma vez. Não é uma sincronização automática: cada envio e cada importação começam com um toque seu, e as anotações à mão não vão no MusicXML. A sua letra vai por *Treinar com minha letra > Exportar amostras* e *Importar amostras*.
- **Partituras repetidas:** ao enviar e ao importar, o Pautas compara a música e o título e pergunta, para cada repetida, se deve pular, substituir ou manter as duas. Ao importar, a substituída fica nas versões. Ao enviar, marque os arquivos que já estão na pasta para que eles sejam comparados, porque o Google Drive não costuma deixar outros apps abrirem uma pasta inteira.
- **Versões:** *Mais > Salvar versão* guarda como a partitura está. Em *Versões* dá para restaurar uma ou deslizar para o lado e apagar.
- **Teclado:** ⌘Z, ⇧⌘Z, ⌘C, ⌘X, ⌘V, ⌘A, espaço, setas e apagar.

Um compasso com fundo vermelho tem música demais, e com fundo laranja tem música de menos.

### O que dá para escrever à mão

Figuras e pausas de semibreve a fusa, acordes, colchetes e barras, pontos, acidentes, ligaduras, claves, armaduras de dois ou mais acidentes, fórmulas de compasso, barras de compasso, articulações, dinâmica, reguladores e cifras. Rabiscar por cima apaga. Quiálteras, textos, letra, apojaturas e andamento são postos pelas ferramentas.

## Limites conhecidos

- O reconhecimento foi testado com traços simulados por programa, **não com um Apple Pencil de verdade**. Espere erros no começo. Ensinar os traços que falharem ajuda.
- Até duas vozes por pauta. Não há fórmulas de compasso aditivas. Letra e apojaturas são postas pelos menus, não pela escrita à mão. À mão, as cifras vão até tipos como `m7`, `7M`, `6`, `9`, `11`, `13`, `°` e `+`, com ou sem baixo.
- Os sons vêm de um banco SoundFont. São amostras de instrumentos reais, mas não têm as articulações de uma biblioteca orquestral profissional.
- Importar MIDI exige adivinhar o ritmo, então confira o resultado. MusicXML é o formato mais fiel para trocar partituras com outros programas.

## Desenvolver

| Pasta | Conteúdo |
|---|---|
| `PautasCore/` | Pacote Swift sem interface: modelo, edição, diagramação, reconhecimento, MIDI, MusicXML e projetos |
| `App/` | App em SwiftUI, PencilKit e AVFoundation, com testes |
| `Treino/` | Treino da rede de reconhecimento |

- Núcleo, em Linux ou Mac: `cd PautasCore && swift test`
- App, no Mac: abra `App/Pautas.xcodeproj` no Xcode 26. Sem Mac, a integração contínua do GitHub compila, testa num simulador de iPad e guarda as capturas de tela em cada pull request.
- Nova versão: mude o número em `VERSAO` e as notas em `NOTAS.md`. Ao chegar à `main`, o `.ipa` é publicado em Releases.

## Licenças de terceiros

- Fonte musical Bravura: SIL Open Font License, em `App/Pautas/Fontes`.
- Sons GeneralUser GS, de S. Christian Collins: uso livre em programas. O autor avisa que não pode garantir a origem de cada amostra. Texto em `App/Pautas/Sons`.
- A rede de reconhecimento foi treinada com o conjunto HOMUS, que **não declara licença**. Esclareça isso com os autores antes de vender o app. Detalhes em `Treino/LEIAME.md`.
