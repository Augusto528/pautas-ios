Pautas 2.1.0 para iPad (iPadOS 18 ou mais novo).

**Como instalar pelo Windows:** siga o passo a passo do [README](https://github.com/Augusto528/pautas-ios#instalar-pelo-windows-sem-mac). O arquivo `Pautas.ipa` não é assinado; o Sideloadly assina com o seu Apple ID. Com conta gratuita, é preciso renovar a cada 7 dias.

**O que muda na 2.1.0:** as ideias e as mudanças visuais da última revisão.

- **Modo de leitura:** botão "Ler". Tela limpa, vira a página com um toque nas laterais, arrastando, pelas setas do teclado ou por um pedal Bluetooth. Deitado, mostra duas páginas.
- **Anotações à mão** na leitura, em quatro cores e com borracha. Não viram notas, acompanham o compasso e não saem no PDF.
- **Repertórios:** listas em ordem. No fim de uma música, a próxima página é a música seguinte.
- **Biblioteca:** busca por título, compositor ou nome em todas as pastas, ordem por data ou nome, e o arquivo com o mesmo nome do título.
- **Backup completo:** um ZIP com volumes, tamanho da pauta, anotações e repertórios. O ZIP de MusicXML continua, para levar ao Android.
- **Google Drive:** sincroniza as partituras com a pasta Pautas. Precisa de um ID do Google Cloud, criado uma vez; o passo a passo está na tela.
- **Colar:** o trecho é reescrito para a transposição do instrumento de destino e leva também as cifras de compassos vazios. "Colar só as cifras" não mexe nas notas.
- **Teclado MIDI:** com a ferramenta de inserir, a nota tocada entra no cursor com a figura escolhida. Notas tocadas juntas viram acorde.
- **Reprodução:** "Repetir sem parar" vale para a música inteira, e há swing nas colcheias.
- **Partes:** qualquer combinação à vista, e todas as partes em um PDF só.
- **Visual:** barra de baixo com as figuras e três grupos (Expressão, Texto, Edição), Colar ao lado de Copiar, cursor em latão, nome nos ícones de cima, janela do compasso em duas abas, mesa de som com botões que acendem. Partitura sem título não imprime mais "Sem título".

**Verificado:** os testes automáticos da parte musical e das regras da sincronização. No simulador de iPad: som, WAV e PDF, traço do lápis virando nota ou anotação, e as telas principais.

**Ainda não verificado:** o app não foi usado em um iPad de verdade, nem com Apple Pencil, pedal ou teclado MIDI. A sincronização ainda não foi feita com uma conta do Google. Guarde um backup completo antes de ligar o Drive.
