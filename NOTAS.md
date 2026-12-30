Pautas 2.0.1 para iPad (iPadOS 18 ou mais novo).

**Como instalar pelo Windows:** siga o passo a passo do [README](https://github.com/Augusto528/pautas-ios#instalar-pelo-windows-sem-mac). O arquivo `Pautas.ipa` não é assinado; o Sideloadly assina com o seu Apple ID. Com conta gratuita, é preciso renovar a cada 7 dias.

**O que muda na 2.0.1:** outra revisão completa do código, só com correções.

- **Repetições:** a 3ª casa e as seguintes agora são tocadas.
- **Anacruse:** trocar a fórmula no primeiro compasso não desfaz mais o compasso incompleto.
- **Apagar uma quiáltera:** as notas seguintes do compasso ficam no lugar.
- **Acordes com a mesma nota natural e alterada**, como Fá e Fá♯: cada uma tem a sua cabeça, e nenhuma some ao transpor ou importar.
- **Bateria:** mais sons são reconhecidos ao importar MIDI, e o som de uma nota fora das posições usuais não muda mais entre aberturas do app.
- **Instrumentos:** trocar um instrumento com três pautas ou mais não fecha mais o app.
- **Ajustes do compasso:** inserir um compasso antes ou apagar o atual não passa mais a letra de ensaio para o compasso errado.
- **Partes visíveis:** ao esconder uma parte, as notas dela saem da seleção e não são apagadas por engano.
- **Nada se perde:** o que você acabou de escrever entra ao tocar, exportar, guardar ou restaurar uma versão, e ao abrir outra partitura pelo app Arquivos.
- **Reprodução:** o cursor continua andando enquanto a página rola.

**Verificado:** os testes automáticos da parte musical (edição, diagramação, reconhecimento com traços simulados, MIDI e MusicXML). No simulador de iPad: som de todos os instrumentos, exportação em WAV e PDF, conversão de um traço do PencilKit em nota e a aparência da partitura, a seleção, a reprodução com o cursor e o envio do PDF pela tela.

**Ainda não verificado:** o app não foi usado em um iPad de verdade nem com um Apple Pencil. Guarde cópias das partituras importantes.
