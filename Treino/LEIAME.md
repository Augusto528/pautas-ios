# Treino do reconhecedor

`treinar.py` gera `PautasCore/Sources/PautasCore/Resources/symbols.bin`, a rede que classifica símbolos manuscritos.
O mesmo arquivo é usado pela versão Android.

- Dados: HOMUS 2.0, escrita musical de 100 pessoas (Calvo-Zaragoza e Oncina, 2014). Os dados não fazem parte deste repositório.
- Acerto de 93,7% com 20 pessoas que ficaram fora do treino, medido pelo script.
- **Licença**: os autores não informam a licença do HOMUS. Consulte-os antes de uma distribuição comercial do app.

Para somar as amostras exportadas em "Treinar com minha letra", junte os arquivos `.json` numa pasta e passe-a no fim:
`python treinar.py <pasta HOMUS> <saida.bin> 12 <pasta de amostras>`. Os dois apps exportam no mesmo formato (`InkTraining.swift`).

A rasterização em `SymbolNet.swift` precisa ser idêntica à de `treinar.py`.

## Rede das cifras (`chords.bin`)

Mesma arquitetura e mesmo formato de `symbols.bin`, treinada no repositório `pautas-android` com `train_chords.py`: letras e algarismos do NIST Special Database 19 (domínio público) e sustenidos, bemóis e "não é cifra" do HOMUS, com a mesma ressalva de licença. As classes estão em `SymbolNet.chordClasses`. O teste `realLetters` usa letras de pessoas que ficaram fora do treino.
