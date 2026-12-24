Pautas 2.0 para iPad (iPadOS 18 ou mais novo).

**Como instalar pelo Windows:** siga o passo a passo do [README](https://github.com/Augusto528/pautas-ios#instalar-pelo-windows-sem-mac). O arquivo `Pautas.ipa` não é assinado; o Sideloadly assina com o seu Apple ID. Com conta gratuita, é preciso renovar a cada 7 dias.

**O que muda na 2.0:** uma revisão completa do código, com os erros encontrados corrigidos.

- **Nada se perde ao sair:** o que você escreveu um instante antes de sair, desfazer ou trocar de app agora vira nota e é salvo. Se não houver como salvar, a partitura não fecha.
- **Partituras muito graves:** notas abaixo do Dó mais grave não impedem mais o projeto de abrir.
- **Barras e casas:** dividir o último compasso mantém a barra final, e compassos novos dentro de uma casa de repetição ficam nela. Dá para marcar 1ª e 2ª na mesma casa.
- **Mover e transpor:** ou todas as notas escolhidas se movem, ou nenhuma. Um arrasto que volta ao lugar não tira mais o acidente.
- **Instrumentos:** trocar o instrumento mantém mudo, solo e as claves do meio. Nomes escritos por você não são renumerados.
- **MusicXML e MIDI:** corrigidos compassos incompletos, armadura quando a bateria vem primeiro, reguladores em piano, acordes em notas ligadas e andamentos extremos.
- **Anacruse:** a duração do compasso incompleto agora pode ser escolhida.
- **Versões:** deslize uma versão para o lado para apagá-la.
- **Mais rápido:** arrastar notas, selecionar tudo, miniaturas da biblioteca e comparação de repetidas. O ZIP da biblioteca é feito sem travar a tela, e uma partitura estragada não impede levar as outras.

**Verificado:** os testes automáticos da parte musical (edição, diagramação, reconhecimento com traços simulados, MIDI e MusicXML). No simulador de iPad: som de todos os instrumentos, exportação em WAV e PDF, conversão de um traço do PencilKit em nota e a aparência da partitura, a seleção, a reprodução com o cursor e o envio do PDF pela tela.

**Ainda não verificado:** o app não foi usado em um iPad de verdade nem com um Apple Pencil. Guarde cópias das partituras importantes.
