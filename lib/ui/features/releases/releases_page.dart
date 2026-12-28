import 'package:flutter/widgets.dart';

import '../../publisher_shell.dart';
import 'queue_pages.dart';

class ReleasesPage extends StatelessWidget {
  const ReleasesPage({super.key});

  @override
  Widget build(BuildContext context) =>
      PublisherPage(title: '发布记录', children: const [QueueList()]);
}
