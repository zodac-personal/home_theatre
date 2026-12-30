# Bragibooks

<img src="../../logos/bragibooks.png" alt="Bragibooks logo" width="64">

Turns an audiobook into a single M4B with its details, cover and chapters, for [AudioBookShelf](audiobookshelf.md).

| Item             | Details                                                                  |
|------------------|--------------------------------------------------------------------------|
| **Host**         | Main                                                                     |
| **Address**      | `http://<main-ip>:4020`, on the LAN only                                 |
| **Compose file** | [`compose/audiobookshelf.yml`](../../compose/audiobookshelf.yml)         |
| **Sign-in**      | None, so anyone on the LAN can use it                                    |
| **Data**         | `storage/bragibooks/`; new files in `<DATA_DIRECTORY>/bragibooks/output` |
| **Backup**       | [Full backup](../backups.md#full-backups), without the new files         |
| **Upstream**     | [djdembeck/bragibooks](https://github.com/djdembeck/bragibooks)          |

## Converting a book

It takes MP3, M4A and M4B files. It reads books straight from the library (`BOOKS_DIRECTORY`), but can't change anything there: the new file
goes into `<DATA_DIRECTORY>/bragibooks/output/` on the NAS.

1. The book must be in the library, so put one from elsewhere there first.
2. In **Import**, open the reader's folder, then the author's, and tick the **checkbox beside the book's folder**. Don't open that folder and
   tick its files: each one would become a book of its own.
3. Match it with the right book, release and narrator. The details can also be edited by hand.
4. Check the **year**. It must be the one in the ebook's folder name, or AudioBookShelf shows two books. Without a year, the folder is
   named `() <title>`.
5. Queue it, and wait for it to finish. MP3s are converted, which takes longest. M4Bs that need no conversion take seconds.
6. Listen to a few chapter starts, then move the old audio files out of the book's folder in the library, and the M4B in, from
   `output/<author>/(<year>) <title>/`. The `.chapters.txt` file beside it isn't needed.
7. If AudioBookShelf already had the book, [clear its saved details](#audiobookshelf-still-shows-the-old-chapters).

## Chapters

- The release's chapters in AudiobookDB are used, with their names. They only fit the same recording, so pick the release with the same
  narrator and length. A job fails if chapters start after the end of the audio.
- Without those, it uses the first file's own chapters, or else makes one per file: **Chapter 01**, **Chapter 02** and so on. For several
  M4Bs that each have chapters, [only the first one's are kept](https://github.com/djdembeck/m4b-merge/issues/461).

## AudioBookShelf still shows the old chapters

AudioBookShelf saves each book's details, chapters included, in its own `metadata.json`, which wins over what is in the audio file. So a book
it already had keeps the old chapters and narrator, even after a re-scan. To make it read the M4B instead:

1. Wait until AudioBookShelf lists the M4B as the book's only audio file.
2. On Main, in the repository, move the saved details aside. The ID is at the end of the address of the book's page:

   ```bash
   sudo mv storage/audiobookshelf/metadata/items/<id>/metadata.json{,.old}
   ```

3. Re-scan the book in AudioBookShelf.

Listening progress is kept, but details edited by hand in AudioBookShelf (such as tags) are lost, and must be entered again.

## Behaviour to know about

- A full backup stops it, along with AudioBookShelf, so don't start one during a conversion.
- It needs free space on the NAS for a second copy of the book. The size of the book doesn't matter otherwise.
